import AppKit
import RexLightsCore

/// The alert sounds on this Mac, and a way to hear one before picking it.
@MainActor
enum Sounds {
    struct Available: Equatable {
        /// macOS's own alert sounds.
        var system: [String] = []
        /// Sounds added to ~/Library/Sounds or /Library/Sounds.
        var added: [String] = []

        func contains(_ name: String) -> Bool { system.contains(name) || added.contains(name) }
    }

    static var userFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Sounds", isDirectory: true)
    }

    /// Everything `NSSound(named:)` can find, read from disk each time so
    /// newly added files show up.
    static func available() -> Available {
        func files(_ path: String) -> [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        }
        let system = SoundList.names(from: files("/System/Library/Sounds"))
        let added = SoundList.names(from: files(userFolder.path) + files("/Library/Sounds"))
            .filter { !system.contains($0) }
        return Available(system: system, added: added)
    }

    private static var playing: NSSound?

    /// Plays `name`, cutting off a preview that's still playing.
    static func preview(_ name: String) {
        playing?.stop()
        playing = nil
        guard !name.isEmpty, let sound = NSSound(named: NSSound.Name(name)) else { return }
        playing = sound
        sound.play()
    }

    static func openUserFolder() {
        try? FileManager.default.createDirectory(at: userFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(userFolder)
    }
}
