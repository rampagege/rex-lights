import AppKit
import CoreServices
import Observation
import RexLightsCore

/// Calls back (on the main queue) when anything under a folder changes.
@MainActor
final class DirectoryWatcher {
    private var stream: FSEventStreamRef?
    private let handler: @MainActor () -> Void

    init(url: URL, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.handler() }
        }
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, [url.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        ) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}

/// The pets folder: lists packs, loads the selected one, reloads it when its
/// files change, and listens for `RexLights mcp` switching pets.
@MainActor
@Observable
final class PetLibrary {
    static let appID = "dev.rexlights.RexLights"
    static let petChanged = Notification.Name("dev.rexlights.RexLights.petChanged")

    @ObservationIgnored let store = PetPackStore()
    private(set) var packs: [String] = []
    private(set) var skin: PetSkin?
    private(set) var error: String?
    @ObservationIgnored var onSkinChange: (() -> Void)?

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var loaded: (name: String, signature: String)?
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(settings: AppSettings) {
        self.settings = settings
    }

    func start() {
        do {
            try store.ensureRoot()
        } catch {
            self.error = error.localizedDescription
        }
        installSampleIfNeeded()
        store.writeGuide()
        watcher = DirectoryWatcher(url: store.root) { [weak self] in self?.refresh() }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Self.petChanged, object: nil, queue: .main
        ) { [weak self] note in
            let name = note.object as? String ?? ""
            MainActor.assumeIsolated { self?.switchFromOutside(to: name) }
        }
        refresh()
    }

    /// Re-lists packs and reloads the selected one if it or its files changed.
    func refresh() {
        packs = store.packNames()
        let name = settings.petPack
        guard !name.isEmpty, PetPackName.problem(name) == nil else {
            if loaded != nil || skin != nil || error != nil {
                loaded = nil
                skin = nil
                error = nil
                onSkinChange?()
            }
            return
        }
        let signature = store.signature(name)
        if let loaded, loaded.name == name, loaded.signature == signature { return }
        loaded = (name, signature)
        do {
            skin = try PetImages.loadSkin(name, store: store)
            error = nil
        } catch {
            skin = nil
            self.error = L(
                "Couldn't load \"\(name)\"; showing \(PetPackName.builtinName) instead. \(error.localizedDescription)",
                "「\(name)」没能加载，先用\(PetPackName.builtinName)顶上：\(error.localizedDescription)"
            )
        }
        onSkinChange?()
    }

    func openFolder() {
        NSWorkspace.shared.open(store.root)
    }

    /// `claude mcp add` line for this copy of the app.
    var mcpCommand: String {
        let path = Bundle.main.executablePath ?? "/Applications/Rex Lights.app/Contents/MacOS/RexLights"
        return "claude mcp add --scope user rex-lights -- \"\(path)\" mcp"
    }

    /// Any process can post the notification, so only accept real pack names.
    private func switchFromOutside(to name: String) {
        guard name.isEmpty || store.exists(name) else { return }
        settings.petPack = name
        settings.petVisible = true
        refresh()
    }

    private func installSampleIfNeeded() {
        let key = "sampleCatInstalled"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        if !store.exists(SampleCat.name) {
            // Try again next launch if this fails.
            guard (try? store.save(
                name: SampleCat.name,
                manifest: SampleCat.manifest,
                files: SampleCat.files.mapValues { Data($0.utf8) }
            )) != nil else { return }
        }
        UserDefaults.standard.set(true, forKey: key)
    }
}
