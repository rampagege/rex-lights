import AppKit
import Observation
import RexLightsCore

/// Checks GitHub releases for a newer Rex Lights, and installs one: the zip
/// must carry a valid signature from the release key, be Rex Lights at the
/// advertised version, and pass `codesign --verify`; it replaces the app
/// once the app has quit, then opens it again.
@MainActor
@Observable
final class Updater {
    nonisolated static let repo = "rampagege/rex-lights"
    /// The public half of `~/.config/rex-lights-release/update.key`.
    nonisolated static let publicKey = "cNeEkEW/i/Q+33zjH9zaMS5y75oXv/W16PsnnOrdjwg="
    nonisolated static let bundleID = "dev.rexlights.RexLights"
    static let checkInterval: TimeInterval = 6 * 60 * 60

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(UpdateRelease)
        case installing(UpdateRelease)
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var lastChecked: Date?
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private var timer: Timer?

    init(settings: AppSettings) {
        self.settings = settings
    }

    nonisolated static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// The release waiting to be installed, if any.
    var available: UpdateRelease? {
        if case let .available(release) = state { return release }
        return nil
    }

    var isInstalling: Bool {
        if case .installing = state { return true }
        return false
    }

    /// Checks a little after launch, then every few hours, while allowed.
    func start() {
        Task.detached(priority: .utility) { await Self.packPrevious() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Self.checkInterval, repeats: true) { _ in
            MainActor.assumeIsolated { _ = Task { await self.checkIfAllowed() } }
        }
        Task {
            try? await Task.sleep(for: .seconds(20))
            await checkIfAllowed()
        }
    }

    private func checkIfAllowed() async {
        guard settings.checkForUpdates else { return }
        switch state {
        case .checking, .installing: return
        default: await check()
        }
    }

    func check() async {
        // A check mid-install would offer the same update again, and a second
        // install would work in the same folder as the first.
        switch state {
        case .checking, .installing: return
        default: break
        }
        state = .checking
        onChange?()
        do {
            if let release = try await Self.latest(), AppVersion.isNewer(release.version, than: Self.currentVersion) {
                state = .available(release)
            } else {
                state = .upToDate
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
        lastChecked = Date()
        onChange?()
    }

    /// Downloads and checks the update, then quits so it can be put in place.
    func install(_ release: UpdateRelease) async {
        guard !isInstalling else { return }
        state = .installing(release)
        onChange?()
        do {
            let app = try await Self.download(release)
            try Self.replaceAfterQuit(with: app)
            NSApp.terminate(nil)
        } catch {
            state = .failed(error.localizedDescription)
            onChange?()
        }
    }

    // MARK: Steps

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    nonisolated static func latest() async throws -> UpdateRelease? {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("rex-lights-updater", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard status == 200 else {
            throw Failure(message: L("GitHub answered \(status)", "GitHub 返回了 \(status)"))
        }
        return try UpdateRelease.parse(data)
    }

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Rex Lights Update", isDirectory: true)
    }

    /// The new app, unpacked and checked, ready to be moved into place.
    nonisolated static func download(_ release: UpdateRelease) async throws -> URL {
        func fetch(_ url: URL) async throws -> Data {
            var request = URLRequest(url: url)
            request.setValue("rex-lights-updater", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 600
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw Failure(message: L("Couldn't download \(url.lastPathComponent)", "下载 \(url.lastPathComponent) 失败"))
            }
            return data
        }
        let zip = try await fetch(release.zip)
        let signature = String(decoding: try await fetch(release.signature), as: UTF8.self)
        guard UpdateSigning.verify(zip, signature: signature, publicKey: publicKey) else {
            throw Failure(message: L("The update's signature is wrong; discarded.", "更新包的签名不对，已丢弃。"))
        }

        let fm = FileManager.default
        let root = folder.appendingPathComponent(release.version, isDirectory: true)
        try? fm.removeItem(at: root)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let zipURL = root.appendingPathComponent("RexLights.zip")
        try zip.write(to: zipURL)
        guard run("/usr/bin/ditto", ["-x", "-k", zipURL.path, root.path]) else {
            throw Failure(message: L("Couldn't unpack the update.", "解压更新包失败。"))
        }
        try? fm.removeItem(at: zipURL)

        let app = root.appendingPathComponent("Rex Lights.app", isDirectory: true)
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == bundleID else {
            throw Failure(message: L("The update isn't Rex Lights.", "更新包不是 Rex Lights。"))
        }
        guard info?["CFBundleShortVersionString"] as? String == release.version else {
            throw Failure(message: L("The update's version doesn't match.", "更新包的版本号对不上。"))
        }
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) else {
            throw Failure(message: L("The update's code signature is invalid.", "更新包的代码签名无效。"))
        }
        return app
    }

    /// Hands the swap to a small script that waits for this process to end,
    /// keeps the old app in the cache folder (see packPrevious), moves the new one in and opens it.
    static func replaceAfterQuit(with newApp: URL) throws {
        let current = Bundle.main.bundleURL
        guard current.pathExtension == "app" else {
            throw Failure(message: L("Not running from Rex Lights.app, so it can't replace itself.", "不是从 Rex Lights.app 运行的，没法替换自己。"))
        }
        // Checked before quitting: once the app has quit, a failed move has
        // nobody to tell. An app opened straight from Downloads runs from a
        // read-only copy (App Translocation).
        let fm = FileManager.default
        guard !current.path.contains("/AppTranslocation/"),
              fm.isWritableFile(atPath: current.deletingLastPathComponent().path),
              fm.isWritableFile(atPath: current.path)
        else {
            throw Failure(message: L(
                "Rex Lights can't replace itself where it is. Move it to Applications (or a folder you can write to), open it from there and try again.",
                "Rex Lights 在当前位置没法替换自己。把它移到“应用程序”（或你有写权限的文件夹），从那里打开后再试。"
            ))
        }
        let previous = folder.appendingPathComponent("previous", isDirectory: true)
        try fm.createDirectory(at: previous, withIntermediateDirectories: true)
        func quote(_ url: URL) -> String { "'" + url.path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let old = previous.appendingPathComponent("Rex Lights.app")
        let script = """
        #!/bin/sh
        # Written by Rex Lights: swap in the update once the app has quit, then open it.
        while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done
        rm -rf \(quote(old))
        if ! mv \(quote(current)) \(quote(old)); then open \(quote(current)); exit 1; fi
        if ! mv \(quote(newApp)) \(quote(current)); then mv \(quote(old)) \(quote(current)); open \(quote(current)); exit 1; fi
        open \(quote(current))
        """
        let scriptURL = folder.appendingPathComponent("install.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [scriptURL.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    /// Zips the app the last update replaced. As an app it would show up next
    /// to this one in Spotlight, and could be opened in its place. Done here
    /// and not in the install script, which the version before wrote.
    nonisolated static func packPrevious() async {
        let previous = folder.appendingPathComponent("previous", isDirectory: true)
        let old = previous.appendingPathComponent("Rex Lights.app", isDirectory: true)
        let fm = FileManager.default
        guard Bundle.main.bundleURL.pathExtension == "app", fm.fileExists(atPath: old.path) else { return }
        // Someone may have opened it: leave a running app alone.
        let path = old.resolvingSymlinksInPath().path
        let isRunning = await MainActor.run {
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .contains { $0.bundleURL?.resolvingSymlinksInPath().path == path }
        }
        guard !isRunning else { return }

        let zip = previous.appendingPathComponent("RexLights.zip")
        let partial = previous.appendingPathComponent("RexLights.partial.zip")
        try? fm.removeItem(at: partial)
        guard run("/usr/bin/ditto", ["-c", "-k", "--keepParent", old.path, partial.path]) else {
            try? fm.removeItem(at: partial)
            return
        }
        try? fm.removeItem(at: zip)
        guard (try? fm.moveItem(at: partial, to: zip)) != nil else { return }
        run("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-u", old.path])
        try? fm.removeItem(at: old)
    }

    @discardableResult
    nonisolated static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}

/// `RexLights release-keygen` and `RexLights release-sign ZIP`, for scripts/release.sh.
enum ReleaseTool {
    static var keyFile: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/rex-lights-release/update.key")
    }

    /// Makes the update key (once) and prints its public half for Updater.publicKey.
    static func keygen() -> Int32 {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: keyFile.path) else {
            FileHandle.standardError.write(Data("\(keyFile.path) already exists\n".utf8))
            return 1
        }
        let key = UpdateSigning.makeKey()
        do {
            try fm.createDirectory(at: keyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try key.privateKey.write(to: keyFile)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            return 1
        }
        print(key.publicKey)
        return 0
    }

    /// Writes ZIP.sig next to ZIP.
    static func sign(_ path: String) -> Int32 {
        do {
            let key = try Data(contentsOf: keyFile)
            let zip = try Data(contentsOf: URL(fileURLWithPath: path))
            let signature = try UpdateSigning.sign(zip, privateKey: key)
            guard UpdateSigning.verify(zip, signature: signature, publicKey: Updater.publicKey) else {
                FileHandle.standardError.write(Data("the update key doesn't match Updater.publicKey\n".utf8))
                return 1
            }
            try signature.write(toFile: path + ".sig", atomically: true, encoding: .utf8)
            print(path + ".sig")
            return 0
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            return 1
        }
    }
}

extension Updater.State {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}
