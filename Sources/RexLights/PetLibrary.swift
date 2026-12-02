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
    /// The packs that ship with the app, written beside the pets folder.
    @ObservationIgnored let builtinStore = PetPackStore(root: BuiltinPets.defaultRoot, checksNames: false)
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
        do {
            try BuiltinPets.install(at: builtinStore.root)
        } catch {
            self.error = error.localizedDescription
        }
        // The orange cat used to be copied into the pets folder; it's built in now.
        let moved = BuiltinPets.retireCopies(in: store)
        if let replacement = moved[settings.petPack] { settings.petPack = replacement }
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
        let source: (store: PetPackStore, folder: String, title: String)
        switch PetChoice(name) {
        case .glowblob:
            showGlowblob()
            return
        case let .builtin(pet):
            // Saved under another of its names (by the MCP server, say): keep
            // the id, and load it now (at launch nobody is told of the change).
            if name != pet.id { settings.petPack = pet.id }
            source = (builtinStore, pet.id, pet.displayName)
        case let .pack(folder):
            guard PetPackName.problem(folder) == nil else {
                showGlowblob()
                return
            }
            source = (store, folder, folder)
        }
        let key = source.store.url(for: source.folder).path
        let signature = source.store.signature(source.folder)
        if let loaded, loaded.name == key, loaded.signature == signature { return }
        loaded = (key, signature)
        do {
            skin = try PetImages.loadSkin(source.folder, store: source.store)
            error = nil
        } catch {
            skin = nil
            self.error = L(
                "Couldn't load \"\(source.title)\"; showing \(PetPackName.builtinName) instead. \(error.localizedDescription)",
                "「\(source.title)」没能加载，先用\(PetPackName.builtinName)顶上：\(error.localizedDescription)"
            )
        }
        onSkinChange?()
    }

    private func showGlowblob() {
        guard loaded != nil || skin != nil || error != nil else { return }
        loaded = nil
        skin = nil
        error = nil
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

    /// Any process can post the notification, so only accept real pet names.
    private func switchFromOutside(to name: String) {
        switch PetChoice(name) {
        case .glowblob:
            settings.petPack = ""
        case let .builtin(pet):
            settings.petPack = pet.id
        case let .pack(folder):
            guard store.exists(folder) else { return }
            settings.petPack = folder
        }
        settings.petVisible = true
        refresh()
    }
}
