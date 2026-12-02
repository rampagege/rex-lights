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
    /// its outputs are let go, even while a child it left holds them open.
    func run(_ args: [String], stdin: Data? = nil, timeout: TimeInterval = 10) async throws -> Data {
        let executable = self.executable
        let fullArgs = Self.globalArgs + serverArgs + args
        return try await withCheckedThrowingContinuation { continuation in
            let call = RexCall { continuation.resume(with: $0) }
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
                process.terminationHandler = { call.exited($0.terminationStatus) }

                do {
                    try process.run()
                } catch {
                    call.finish(.failure(error))
                    return
                }
                call.read(out, isOutput: true)
                call.read(err, isOutput: false)

                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    guard call.finish(.failure(RexCLIError.timedOut)), process.isRunning else { return }
                    process.terminate()
                    DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                    }
                }

                if let stdin, let input { call.write(stdin, to: input) }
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

private final class DataBox: @unchecked Sendable {
    var data = Data()
}

/// One `rex` run. Writes its input and collects both outputs as they come,
/// without a thread blocked on any of them, and answers once: when the
/// process has exited and closed both outputs, or earlier with `finish`
/// (the timeout). Answering lets all three pipes go, so a child still
/// holding them keeps no descriptors or threads here.
private final class RexCall: @unchecked Sendable {
    private let lock = NSLock()
    private var output = Data()
    private var errors = Data()
    private var openOutputs = 2
    private var status: Int32?
    private var done = false
    private var sources: [DispatchSourceRead] = []
    private var writer: DispatchIO?
    private let answer: @Sendable (Result<Data, Error>) -> Void

    init(_ answer: @escaping @Sendable (Result<Data, Error>) -> Void) { self.answer = answer }

    /// Reads one of the process's outputs until it closes or the call ends.
    func read(_ pipe: Pipe, isOutput: Bool) {
        // A copy of the descriptor the source owns: closed once the source
        // is cancelled, after any read in progress, never twice.
        let fd = dup(pipe.fileHandleForReading.fileDescriptor)
        try? pipe.fileHandleForReading.close()
        guard fd >= 0 else { return closed() }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .utility))
        source.setEventHandler { [weak self, weak source] in
            var buffer = [UInt8](repeating: 0, count: 65_536)
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count > 0 {
                self?.append(buffer[..<count], isOutput: isOutput)
            } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
                source?.cancel()
                self?.closed()
            }
        }
        source.setCancelHandler { close(fd) }
        let started = lock.withLock { () -> Bool in
            guard !done else { return false }
            sources.append(source)
            return true
        }
        source.resume()
        if !started { source.cancel() }
    }

    /// Writes `data` to the process's input, then closes it (end of input),
    /// unless the call ends first.
    func write(_ data: Data, to pipe: Pipe) {
        let fd = dup(pipe.fileHandleForWriting.fileDescriptor)
        try? pipe.fileHandleForWriting.close()
        guard fd >= 0 else { return }
        // A `rex` gone before reading it all is an error, not a SIGPIPE.
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        let channel = DispatchIO(type: .stream, fileDescriptor: fd, queue: .global(qos: .utility)) { _ in close(fd) }
        let started = lock.withLock { () -> Bool in
            guard !done else { return false }
            writer = channel
            return true
        }
        guard started else { return channel.close(flags: .stop) }
        let bytes = data.withUnsafeBytes { DispatchData(bytes: $0) }
        channel.write(offset: 0, data: bytes, queue: .global(qos: .utility)) { finished, _, error in
            if error != 0 { channel.close(flags: .stop) } else if finished { channel.close() }
        }
    }

    func exited(_ status: Int32) {
        lock.withLock { self.status = status }
        answerIfComplete()
    }

    /// Answers with `result` unless the call has answered already, and
    /// stops reading. Returns whether this was the answer.
    @discardableResult
    func finish(_ result: Result<Data, Error>) -> Bool {
        let pipes = lock.withLock { () -> (sources: [DispatchSourceRead], writer: DispatchIO?)? in
            guard !done else { return nil }
            done = true
            defer { sources = []; writer = nil }
            return (sources, writer)
        }
        guard let pipes else { return false }
        pipes.sources.forEach { $0.cancel() }
        pipes.writer?.close(flags: .stop)
        answer(result)
        return true
    }

    private func append(_ bytes: ArraySlice<UInt8>, isOutput: Bool) {
        lock.withLock {
            if isOutput { output.append(contentsOf: bytes) } else { errors.append(contentsOf: bytes) }
        }
    }

    private func closed() {
        lock.withLock { openOutputs -= 1 }
        answerIfComplete()
    }

    private func answerIfComplete() {
        let result = lock.withLock { () -> Result<Data, Error>? in
            guard !done, openOutputs == 0, let status else { return nil }
            if status == 0 { return .success(output) }
            return .failure(RexCLIError.failed(status: status, stderr: String(decoding: errors, as: UTF8.self)))
        }
        if let result { finish(result) }
    }
}
