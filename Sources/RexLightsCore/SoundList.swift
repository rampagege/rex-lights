import Foundation

/// The sounds a person can pick for an alert, by the name `NSSound(named:)`
/// plays them under.
public enum SoundList {
    public static let extensions: Set<String> = ["aiff", "aif", "wav", "caf", "mp3", "m4a"]

    /// One alert per update. A muted event leaves room for the next one.
    /// Initial snapshots are silent in the monitor. After that, a short-lived
    /// agent may report a failure before we have ever seen it working.
    /// - Parameter turnEnded: an agent has just replied and left only
    ///   background work running (`BackgroundTurns`). Its light stays on
    ///   `working`, so the signals don't tell.
    public static func alert(previous: [String: Signal], current: [String: Signal],
                             needed: String, failed: String, finished: String,
                             turnEnded: Bool = false, background: String = "") -> String? {
        for (signal, name) in [(Signal.needsYou, needed), (.failed, failed), (.finished, finished)] where !name.isEmpty {
            if current.contains(where: { id, value in
                value == signal && previous[id] != signal && (signal != .finished || previous[id] != nil)
            }) { return name }
        }
        return turnEnded && !background.isEmpty ? background : nil
    }

    /// Playable names from a folder's file names: no extension, each once,
    /// sorted the way Finder does.
    public static func names(from files: [String]) -> [String] {
        var seen = Set<String>()
        var names: [String] = []
        for file in files {
            let path = file as NSString
            guard extensions.contains(path.pathExtension.lowercased()) else { continue }
            let name = path.deletingPathExtension
            guard !name.isEmpty, !name.hasPrefix("."), seen.insert(name).inserted else { continue }
            names.append(name)
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The sound to use when none has been saved yet: older versions only had
    /// an on/off switch, which played `legacySound`. "" means no sound.
    public static func migrated(stored: String?, legacyOn: Bool?, defaultOn: Bool, legacySound: String) -> String {
        if let stored { return stored }
        return (legacyOn ?? defaultOn) ? legacySound : ""
    }
}
