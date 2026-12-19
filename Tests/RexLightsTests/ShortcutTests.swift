import AppKit
import Carbon.HIToolbox
import Testing
@testable import RexLights

@MainActor
struct ShortcutTests {
    @Test func oldPreferencesAndDefaultsStillWork() {
        let overview = ["optionGrave", "controlOptionGrave", "optionCommandO"]
        let jump = ["optionShiftGrave", "controlOptionJ", "optionCommandJ"]
        #expect(ShortcutAction.overview.presets.map(\.rawValue) == overview)
        #expect(ShortcutAction.jump.presets.map(\.rawValue) == jump)
        #expect(ShortcutAction.overview.defaultShortcut == .optionGrave)
        #expect(ShortcutAction.jump.defaultShortcut == .optionShiftGrave)
        for name in overview + jump + ["off"] {
            #expect(Shortcut(rawValue: name)?.rawValue == name)
        }
        #expect(Shortcut.off.menuKey == nil)
        #expect(Shortcut.off.key == nil)
    }

    @Test func recordingMatchesPhysicalKeyAndMenuModifiers() throws {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.option, .command, .shift, .capsLock],
            timestamp: 0, windowNumber: 0, context: nil, characters: "K", charactersIgnoringModifiers: "K",
            isARepeat: false, keyCode: UInt16(kVK_ANSI_K)
        ))
        let shortcut = try #require(Shortcut(event: event))
        #expect(shortcut.key?.code == UInt32(kVK_ANSI_K))
        #expect(shortcut.key?.modifiers == UInt32(optionKey | cmdKey | shiftKey))
        #expect(shortcut.menuKey?.modifiers == [.option, .command, .shift])
        #expect(Shortcut(rawValue: shortcut.rawValue) == shortcut)
        #expect(shortcut.label.hasPrefix("⌥⇧⌘"))
    }

    @Test func specialKeysAndInvalidPreferences() {
        let flags = UInt32(controlKey | optionKey)
        #expect(Shortcut(rawValue: "custom:\(kVK_UpArrow):\(flags):\u{F700}")?.label == "⌃⌥↑")
        #expect(Shortcut(rawValue: "custom:\(kVK_F12):\(flags):\u{F70F}")?.label == "⌃⌥F12")
        #expect(Shortcut(rawValue: "custom:41:\(flags)::")?.menuKey?.key == ":")
        for value in ["bad", "custom:1:0:s", "custom:1:\(shiftKey):S", "custom:999:\(flags):s",
                      "custom:1:\(flags):", "custom:1:\(flags):abc", "custom:\(kVK_Escape):\(flags):x"] {
            #expect(Shortcut(rawValue: value) == nil)
        }
    }

    @Test func conflictingShortcutPreservesBothSettingsEvenWithDifferentLabels() throws {
        let name = "RexLightsTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let custom = Shortcut.combination(code: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | optionKey), character: "k")
        defaults.set(custom.rawValue, forKey: "overviewShortcut")
        defaults.set("controlOptionJ", forKey: "jumpShortcut")
        let settings = AppSettings(defaults: defaults)
        defer { settings.setRecording(true) }
        #expect(settings.overviewShortcut == custom)
        #expect(settings.jumpShortcut == .controlOptionJ)
        let sameKey = Shortcut.combination(code: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | optionKey), character: "κ")
        #expect(settings.choose(sameKey, for: .jump) != nil)
        #expect(settings.choose(.controlOptionJ, for: .overview) != nil)
        #expect(defaults.string(forKey: "overviewShortcut") == custom.rawValue)
        #expect(defaults.string(forKey: "jumpShortcut") == "controlOptionJ")
        #expect(settings.choose(.off, for: .overview) == nil)
        #expect(settings.choose(.off, for: .jump) == nil)
        let restored = AppSettings(defaults: defaults)
        #expect(restored.overviewShortcut == .off)
        #expect(restored.jumpShortcut == .off)
    }
}
