import Foundation

enum RexCLIError: LocalizedError {
    case failed(status: Int32, stderr: String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case let .failed(status, stderr):
            let message = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return message.isEmpty ? "rex exited with status \(status)" : message
        case .timedOut:
            return "rex timed out"
        }
    }
}

/// Runs the `rex` command-line tool. Rex's docs recommend the CLI over talking
/// to the server socket directly, and the CLI finds the server on its own.
struct RexCLI: Sendable {
    let executable: URL
    /// The Rex host to talk to (`rex -S`), as `rex hosts` labels it; nil for this Mac.
    var server: String? = nil

    /// `-S <host>` when talking to another machine.
    var serverArgs: [String] { server.map { ["-S", $0] } ?? [] }

    /// Never start a server just because we looked for one.
    static let globalArgs = ["--autostart=false"]

    /// The environment for every `rex` we start. When Rex Lights itself is
    /// launched from a Rex terminal, REX_BLOCK and friends would scope every
    /// command to that one session, so they are removed.
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        for key in ["REX_BLOCK", "REX_SESSION", "REX_CLIENT", "REX_WINDOW"] {
            env.removeValue(forKey: key)
        }
        return env
    }

    static func locate() -> URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var candidates: [String] = []
        if let custom = UserDefaults.standard.string(forKey: "rexPath"), !custom.isEmpty {
            candidates.append((custom as NSString).expandingTildeInPath)
        }
        candidates += [
            "\(home)/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex",
            "/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex",
            "\(home)/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex",
            "/opt/homebrew/bin/rex",
            "/usr/local/bin/rex",
            "\(home)/.local/bin/rex",
        ]
        if let found = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) {
            return URL(fileURLWithPath: found)
        }
        return locateWithLoginShell()
    }

    /// Apps opened from Finder don't get the user's PATH, so ask a login shell.
    /// Its profile may print a greeting first (the path is the last line) or
    /// hang (given up on after 5 seconds).
    private static func locateWithLoginShell() -> URL? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "command -v rex"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let box = DataBox()
        let read = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            box.data = out.fileHandleForReading.readDataToEndOfFile()
            read.signal()
        }
        guard read.wait(timeout: .now() + 5) == .success else {
            process.terminate()
            return nil
        }
        process.waitUntilExit()
        let path = String(decoding: box.data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty } ?? ""
        guard process.terminationStatus == 0, path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// Runs `rex` to completion and returns its standard output. Returns by
    /// `timeout` either way: a `rex` that ignores SIGTERM gets SIGKILL, and
    /// one whose output a child holds open is left to finish on its own.
    func run(_ args: [String], stdin: Data? = nil, timeout: TimeInterval = 10) async throws -> Data {
        let executable = self.executable
        let fullArgs = Self.globalArgs + serverArgs + args
        return try await withCheckedThrowingContinuation { continuation in
            let finish = Once { continuation.resume(with: $0) }
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = executable
                process.arguments = fullArgs
                process.environment = Self.environment

                let out = Pipe(), err = Pipe()
                process.standardOutput = out
                process.standardError = err
                let input = stdin.map { _ in Pipe() }
                process.standardInput = input ?? FileHandle.nullDevice

                do {
                    try process.run()
                } catch {
                    finish(.failure(error))
                    return
                }

                // Times the whole call, not the process: `rex` may have exited
                // while a child it left behind still holds its output open.
                let timedOut = Flag()
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    guard !finish.isDone else { return }
                    timedOut.set()
                    finish(.failure(RexCLIError.timedOut))
                    guard process.isRunning else { return }
                    process.terminate()
                    DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                    }
                }

                if let stdin, let input {
                    input.fileHandleForWriting.write(stdin)
                    try? input.fileHandleForWriting.close()
                }

                // Drain stderr on another queue so a chatty stderr can't block stdout.
                let errBox = DataBox()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async {
                    errBox.data = err.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let output = out.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                group.wait()

                if timedOut.isSet {
                    finish(.failure(RexCLIError.timedOut))
                } else if process.terminationStatus != 0 {
                    finish(.failure(RexCLIError.failed(
                        status: process.terminationStatus,
                        stderr: String(decoding: errBox.data, as: UTF8.self)
                    )))
                } else {
                    finish(.success(output))
                }
            }
        }
    }
}

/// A long-running process whose standard output is delivered line by line.
final class LineStreamProcess: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var buffer = Data()

    var isRunning: Bool { lock.withLock { process?.isRunning ?? false } }

    func start(
        executable: URL,
        arguments: [String],
        onLine: @escaping @Sendable (Data) -> Void,
        onExit: @escaping @Sendable (Int32) -> Void
    ) throws {
        stop()
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = RexCLI.environment
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let out = Pipe()
        process.standardOutput = out
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self?.consume(chunk, onLine: onLine)
        }
        process.terminationHandler = { [weak self] finished in
            self?.lock.withLock {
                if self?.process === finished { self?.process = nil }
            }
            onExit(finished.terminationStatus)
        }

        try process.run()
        lock.withLock {
            self.buffer.removeAll()
            self.process = process
        }
    }

    func stop() {
        let running = lock.withLock { () -> Process? in
            let p = process
            process = nil
            buffer.removeAll()
            return p
        }
        if let running {
            running.terminationHandler = nil
            (running.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
            if running.isRunning { running.terminate() }
        }
    }

    private func consume(_ chunk: Data, onLine: @Sendable (Data) -> Void) {
        let lines: [Data] = lock.withLock {
            buffer.append(chunk)
            var lines: [Data] = []
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<newline]
                if !line.isEmpty { lines.append(Data(line)) }
                buffer.removeSubrange(buffer.startIndex...newline)
            }
            return lines
        }
        lines.forEach(onLine)
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

private final class DataBox: @unchecked Sendable {
    var data = Data()
}

/// Calls its body with the first result only.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private let body: @Sendable (Result<Data, Error>) -> Void

    init(_ body: @escaping @Sendable (Result<Data, Error>) -> Void) { self.body = body }

    var isDone: Bool { lock.withLock { done } }

    func callAsFunction(_ result: Result<Data, Error>) {
        let first = lock.withLock { () -> Bool in
            defer { done = true }
            return !done
        }
        if first { body(result) }
    }
}
