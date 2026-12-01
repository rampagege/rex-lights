import Foundation
import Observation
import RexLightsCore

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
    var soundWhenNeeded: Bool { didSet { save(soundWhenNeeded, "soundWhenNeeded") } }
    var soundWhenFinished: Bool { didSet { save(soundWhenFinished, "soundWhenFinished") } }

    static let ledLengthRange: ClosedRange<Double> = 4...48
    static let ledHeightRange: ClosedRange<Double> = 3...16
    static let barScaleRange: ClosedRange<Double> = 0.75...2
    static let captionWidthRange: ClosedRange<Double> = 120...480
    static let finishedMinutesRange: ClosedRange<Double> = 1...120
    static let petScaleRange: ClosedRange<Double> = 0.5...2

    init() {
        language = LanguageChoice(rawValue: defaults.string(forKey: "language") ?? "") ?? .system
        barVisible = defaults.object(forKey: "barVisible") as? Bool ?? true
        petVisible = defaults.object(forKey: "petVisible") as? Bool ?? true
        captionVisible = defaults.object(forKey: "captionVisible") as? Bool ?? true
        petPack = defaults.string(forKey: "petPack") ?? ""
        petScale = defaults.object(forKey: "petScale") as? Double ?? 1
        ledMaxLength = defaults.object(forKey: "ledMaxLength") as? Double ?? 20
        ledMinLength = defaults.object(forKey: "ledMinLength") as? Double ?? 8
        ledHeight = defaults.object(forKey: "ledHeight") as? Double ?? 6
        barScale = defaults.object(forKey: "barScale") as? Double ?? 1
        separatorsVisible = defaults.object(forKey: "separatorsVisible") as? Bool ?? true
        captionWidth = defaults.object(forKey: "captionWidth") as? Double ?? 240
        showResting = defaults.object(forKey: "showResting") as? Bool ?? true
        finishedMinutes = defaults.object(forKey: "finishedMinutes") as? Double ?? 30
        soundWhenNeeded = defaults.object(forKey: "soundWhenNeeded") as? Bool ?? true
        soundWhenFinished = defaults.object(forKey: "soundWhenFinished") as? Bool ?? false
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
