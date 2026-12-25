import AppKit
import Observation
import RexLightsCore

@MainActor
@Observable
final class AppSettings {
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var onChange: (() -> Void)?

    var language: LanguageChoice {
        didSet {
            Lang.choice = language
            save(language.rawValue, "language")
        }
    }

    // Which forms are shown.
    var barVisible: Bool { didSet { save(barVisible, "barVisible") } }
    var petVisible: Bool { didSet { save(petVisible, "petVisible") } }
    var captionVisible: Bool { didSet { save(captionVisible, "captionVisible") } }

    // Pet.
    /// Folder name of the pet pack; empty for the built-in blob.
    var petPack: String { didSet { save(petPack, "petPack") } }
    var petScale: Double { didSet { save(petScale, "petScale") } }

    // Light bar layout.
    /// Longest a light gets, when there are few agents.
    var ledMaxLength: Double { didSet { clampLengths(); save(ledMaxLength, "ledMaxLength") } }
    /// Shortest a light gets, when there are many agents.
    var ledMinLength: Double { didSet { clampLengths(); save(ledMinLength, "ledMinLength") } }
    /// The lights' thickness.
    var ledHeight: Double { didSet { save(ledHeight, "ledHeight") } }
    /// Multiplies every size on the bar, text included.
    var barScale: Double { didSet { save(barScale, "barScale") } }
    var separatorsVisible: Bool { didSet { save(separatorsVisible, "separatorsVisible") } }
    var captionWidth: Double { didSet { save(captionWidth, "captionWidth") } }

    // Status.
    var showResting: Bool { didSet { save(showResting, "showResting") } }
    /// How long a finished, unseen result stays bright green.
    var finishedMinutes: Double { didSet { save(finishedMinutes, "finishedMinutes") } }

    // Sounds.
    /// The sound played when an agent needs you, fails or finishes, by name; "" is none.
    var neededSound: String { didSet { save(neededSound, "neededSound") } }
    var failedSound: String { didSet { save(failedSound, "failedSound") } }
    var finishedSound: String { didSet { save(finishedSound, "finishedSound") } }
    /// Played when an agent has replied and only work it left in the
    /// background still runs (`BackgroundTurns`). The finished sound until
    /// one is chosen: both mean "it replied".
    var backgroundSound: String {
        get { chosenBackgroundSound ?? finishedSound }
        set {
            chosenBackgroundSound = newValue
            save(newValue, "backgroundSound")
        }
    }
    private var chosenBackgroundSound: String?
    /// Read the screens of working Antigravity agents to know when they
    /// have replied. Opt in: other screens are read only for previews.
    var readsAntigravity: Bool { didSet { save(readsAntigravity, "readsAntigravity") } }

    // Screen previews.
    /// Resting the pointer on a light shows that agent's screen.
    var hoverPreview: Bool { didSet { save(hoverPreview, "hoverPreview") } }
    /// Opt in separately because these keys take precedence over other apps.
    var hoverDigitKeys: Bool { didSet { save(hoverDigitKeys, "hoverDigitKeys") } }
    /// A button at the light bar's right end opens the overview.
    var overviewButton: Bool { didSet { save(overviewButton, "overviewButton") } }
    @ObservationIgnored let overviewKey = GlobalHotKey(id: 1)
    @ObservationIgnored let jumpKey = GlobalHotKey(id: 2)
    @ObservationIgnored private var recording = false
    /// Opens the overview of every agent's screen.
    private(set) var overviewShortcut: Shortcut { didSet { save(overviewShortcut.rawValue, "overviewShortcut") } }
    /// Set when the shortcut couldn't be registered (another app has it).
    var shortcutProblem: String?
    /// Jumps to the agent that needs you.
    private(set) var jumpShortcut: Shortcut { didSet { save(jumpShortcut.rawValue, "jumpShortcut") } }
    var jumpShortcutProblem: String?
    /// Size of the hover preview, 1 = 900×520 pt of screen.
    var previewScale: Double { didSet { save(previewScale, "previewScale") } }
    /// Look for a newer release on GitHub now and then.
    var checkForUpdates: Bool { didSet { save(checkForUpdates, "checkForUpdates") } }
    /// Previews offer option buttons and a reply field that type into the agent.
    var allowAnswers: Bool { didSet { save(allowAnswers, "allowAnswers") } }
    /// Last state filter chosen in the overview (nil = show all).
    var overviewFilter: Signal? {
        didSet { defaults.set(overviewFilter?.storageKey ?? "", forKey: "overviewFilter") }
    }

    static let ledLengthRange: ClosedRange<Double> = 4...48
    static let ledHeightRange: ClosedRange<Double> = 3...16
    static let barScaleRange: ClosedRange<Double> = 0.75...2
    static let captionWidthRange: ClosedRange<Double> = 120...480
    static let finishedMinutesRange: ClosedRange<Double> = 1...120
    static let petScaleRange: ClosedRange<Double> = 0.5...2
    static let previewScaleRange: ClosedRange<Double> = 0.6...1.75

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        language = LanguageChoice(rawValue: defaults.string(forKey: "language") ?? "") ?? .system
        barVisible = defaults.object(forKey: "barVisible") as? Bool ?? true
        petVisible = defaults.object(forKey: "petVisible") as? Bool ?? true
        // Hidden until opened with the toggle on the bar.
        captionVisible = defaults.object(forKey: "captionVisible") as? Bool ?? false
        petPack = defaults.string(forKey: "petPack") ?? BuiltinPets.defaultPet.id
        petScale = defaults.object(forKey: "petScale") as? Double ?? 1
        ledMaxLength = defaults.object(forKey: "ledMaxLength") as? Double ?? 20
        ledMinLength = defaults.object(forKey: "ledMinLength") as? Double ?? 8
        ledHeight = defaults.object(forKey: "ledHeight") as? Double ?? 6
        barScale = defaults.object(forKey: "barScale") as? Double ?? 1
        separatorsVisible = defaults.object(forKey: "separatorsVisible") as? Bool ?? true
        captionWidth = defaults.object(forKey: "captionWidth") as? Double ?? 240
        showResting = defaults.object(forKey: "showResting") as? Bool ?? true
        finishedMinutes = defaults.object(forKey: "finishedMinutes") as? Double ?? 30
        neededSound = SoundList.migrated(
            stored: defaults.string(forKey: "neededSound"),
            legacyOn: defaults.object(forKey: "soundWhenNeeded") as? Bool, defaultOn: true, legacySound: "Glass"
        )
        failedSound = defaults.string(forKey: "failedSound") ?? "Basso"
        finishedSound = SoundList.migrated(
            stored: defaults.string(forKey: "finishedSound"),
            legacyOn: defaults.object(forKey: "soundWhenFinished") as? Bool, defaultOn: false, legacySound: "Pop"
        )
        chosenBackgroundSound = defaults.string(forKey: "backgroundSound")
        readsAntigravity = defaults.bool(forKey: "readsAntigravity")
        hoverPreview = defaults.object(forKey: "hoverPreview") as? Bool ?? true
        hoverDigitKeys = defaults.bool(forKey: "hoverDigitKeys")
        overviewButton = defaults.object(forKey: "overviewButton") as? Bool ?? true
        overviewShortcut = Shortcut(rawValue: defaults.string(forKey: "overviewShortcut") ?? "") ?? .optionGrave
        jumpShortcut = Shortcut(rawValue: defaults.string(forKey: "jumpShortcut") ?? "") ?? .optionShiftGrave
        allowAnswers = defaults.object(forKey: "allowAnswers") as? Bool ?? true
        overviewFilter = defaults.string(forKey: "overviewFilter").flatMap(Signal.init(storageKey:))
        previewScale = defaults.object(forKey: "previewScale") as? Double ?? 1
        checkForUpdates = defaults.object(forKey: "checkForUpdates") as? Bool ?? true
        Lang.choice = language
    }

    /// Temporarily release both combinations so the recorder can hear
    /// them, including a shortcut that belongs to the other action.
    func setRecording(_ active: Bool) {
        recording = active
        if active {
            overviewKey.unregister()
            jumpKey.unregister()
        } else {
            applyShortcuts()
        }
    }

    func applyShortcuts() {
        guard !recording else { return }
        shortcutProblem = overviewKey.apply(overviewShortcut)
        jumpShortcutProblem = jumpKey.apply(jumpShortcut)
    }

    /// Commit only after Carbon accepts the combination.
    func choose(_ shortcut: Shortcut, for action: ShortcutAction) -> String? {
        let other = action == .overview ? jumpShortcut : overviewShortcut
        if shortcut != .off, shortcut.matches(other) {
            return action == .overview
                ? L("Already used to jump to an agent.", "该组合键已用于跳到需要你的 agent。")
                : L("Already used to open the overview.", "该组合键已用于打开总览。")
        }
        let hotKey = action == .overview ? overviewKey : jumpKey
        if let error = hotKey.apply(shortcut) { return error }
        switch action {
        case .overview:
            shortcutProblem = nil
            overviewShortcut = shortcut
        case .jump:
            jumpShortcutProblem = nil
            jumpShortcut = shortcut
        }
        return nil
    }

    /// Keeps min ≤ max whichever slider moved.
    private func clampLengths() {
        if ledMinLength > ledMaxLength { ledMinLength = ledMaxLength }
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        onChange?()
    }
}
