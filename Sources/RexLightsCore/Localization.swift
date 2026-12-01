import Foundation

/// Which language the app speaks: the system's, or one picked in Settings.
public enum LanguageChoice: String, CaseIterable, Sendable {
    case system, english, chinese
}

/// English by default; Chinese when picked in Settings, or when following the
/// system and its first preferred language is Chinese.
public enum Lang {
    /// The system's first preferred language is Chinese. Per-app language in
    /// System Settings counts, since it changes the preferred languages.
    public static let systemIsChinese = Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") ?? false

    /// For tests: REXLIGHTS_LANG=en or zh beats everything else.
    private static let forced: Bool? = {
        guard let value = ProcessInfo.processInfo.environment["REXLIGHTS_LANG"]?.lowercased(), !value.isEmpty else { return nil }
        return value.hasPrefix("zh")
    }()

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored: LanguageChoice = .system

    /// The choice from Settings. Text built after a change uses the new language.
    public static var choice: LanguageChoice {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    public static var isChinese: Bool {
        forced ?? resolve(choice, systemIsChinese: systemIsChinese)
    }

    public static func resolve(_ choice: LanguageChoice, systemIsChinese: Bool) -> Bool {
        switch choice {
        case .system: return systemIsChinese
        case .english: return false
        case .chinese: return true
        }
    }
}

/// Picks the English or Chinese text for the current language.
@inline(__always)
public func L(_ english: String, _ chinese: String) -> String {
    Lang.isChinese ? chinese : english
}
