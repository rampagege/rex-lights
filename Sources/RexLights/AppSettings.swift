import AppKit
import Carbon.HIToolbox
import Observation
import RexLightsCore

/// The system-wide shortcut that opens the overview. A few fixed choices:
/// whichever one is picked, some other app or keyboard layout may want it.
enum OverviewShortcut: String, CaseIterable, Identifiable {
    case optionGrave, controlOptionGrave, optionCommandO, off

    var id: String { rawValue }

    var label: String {
        switch self {
        case .optionGrave: return "⌥`"
        case .controlOptionGrave: return "⌃⌥`"
        case .optionCommandO: return "⌥⌘O"
        case .off: return L("Off", "关")
        }
    }

    /// Carbon key code and modifiers, or nil for off.
    var key: (code: UInt32, modifiers: UInt32)? {
        switch self {
        case .optionGrave: return (UInt32(kVK_ANSI_Grave), UInt32(optionKey))
        case .controlOptionGrave: return (UInt32(kVK_ANSI_Grave), UInt32(controlKey | optionKey))
        case .optionCommandO: return (UInt32(kVK_ANSI_O), UInt32(optionKey | cmdKey))
        case .off: return nil
        }
    }

    /// For showing in a menu item.
    var menuKey: (key: String, modifiers: NSEvent.ModifierFlags)? {
        switch self {
        case .optionGrave: return ("`", [.option])
        case .controlOptionGrave: return ("`", [.control, .option])
        case .optionCommandO: return ("o", [.option, .command])
        case .off: return nil
        }
    }
}

@MainActor
@Observable
final class AppSettings {
    @ObservationIgnored private let defaults = UserDefaults.standard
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
    /// The sound played when an agent needs you or finishes, by name; "" is none.
    var neededSound: String { didSet { save(neededSound, "neededSound") } }
    var finishedSound: String { didSet { save(finishedSound, "finishedSound") } }

    // Screen previews.
    /// Resting the pointer on a light shows that agent's screen.
    var hoverPreview: Bool { didSet { save(hoverPreview, "hoverPreview") } }
    /// A button at the light bar's right end opens the overview.
    var overviewButton: Bool { didSet { save(overviewButton, "overviewButton") } }
    /// Opens the overview of every agent's screen.
    var overviewShortcut: OverviewShortcut { didSet { save(overviewShortcut.rawValue, "overviewShortcut") } }
    /// Set when the shortcut couldn't be registered (another app has it).
    var shortcutProblem: String?
    /// Jumps to the agent that needs you.
    var jumpShortcut: JumpShortcut { didSet { save(jumpShortcut.rawValue, "jumpShortcut") } }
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

    init() {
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
        finishedSound = SoundList.migrated(
            stored: defaults.string(forKey: "finishedSound"),
            legacyOn: defaults.object(forKey: "soundWhenFinished") as? Bool, defaultOn: false, legacySound: "Pop"
        )
        hoverPreview = defaults.object(forKey: "hoverPreview") as? Bool ?? true
        overviewButton = defaults.object(forKey: "overviewButton") as? Bool ?? true
        overviewShortcut = OverviewShortcut(rawValue: defaults.string(forKey: "overviewShortcut") ?? "") ?? .optionGrave
        jumpShortcut = JumpShortcut(rawValue: defaults.string(forKey: "jumpShortcut") ?? "") ?? .optionShiftGrave
        allowAnswers = defaults.object(forKey: "allowAnswers") as? Bool ?? true
        overviewFilter = defaults.string(forKey: "overviewFilter").flatMap(Signal.init(storageKey:))
        previewScale = defaults.object(forKey: "previewScale") as? Double ?? 1
        checkForUpdates = defaults.object(forKey: "checkForUpdates") as? Bool ?? true
        Lang.choice = language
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
