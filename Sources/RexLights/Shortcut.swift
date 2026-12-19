import AppKit
import Carbon.HIToolbox
import RexLightsCore

enum ShortcutAction {
    case overview, jump

    var presets: [Shortcut] {
        switch self {
        case .overview: [.optionGrave, .controlOptionGrave, .optionCommandO]
        case .jump: [.optionShiftGrave, .controlOptionJ, .optionCommandJ]
        }
    }

    var defaultShortcut: Shortcut { self == .overview ? .optionGrave : .optionShiftGrave }
}

/// Register by physical key, retaining the unmodified character for the
/// menu and the shortcut label (including non-US keyboard layouts).
enum Shortcut: Hashable {
    case off
    case combination(code: UInt32, modifiers: UInt32, character: String)

    static let optionGrave = combination(code: UInt32(kVK_ANSI_Grave), modifiers: UInt32(optionKey), character: "`")
    static let controlOptionGrave = combination(code: UInt32(kVK_ANSI_Grave), modifiers: UInt32(controlKey | optionKey), character: "`")
    static let optionCommandO = combination(code: UInt32(kVK_ANSI_O), modifiers: UInt32(optionKey | cmdKey), character: "o")
    static let optionShiftGrave = combination(code: UInt32(kVK_ANSI_Grave), modifiers: UInt32(optionKey | shiftKey), character: "`")
    static let controlOptionJ = combination(code: UInt32(kVK_ANSI_J), modifiers: UInt32(controlKey | optionKey), character: "j")
    static let optionCommandJ = combination(code: UInt32(kVK_ANSI_J), modifiers: UInt32(optionKey | cmdKey), character: "j")

    /// Keep the original preference values for presets and Off.
    private static let legacy: [String: Shortcut] = [
        "off": .off, "optionGrave": .optionGrave, "controlOptionGrave": .controlOptionGrave,
        "optionCommandO": .optionCommandO, "optionShiftGrave": .optionShiftGrave,
        "controlOptionJ": .controlOptionJ, "optionCommandJ": .optionCommandJ
    ]
    private static let flags: [(NSEvent.ModifierFlags, UInt32, String)] = [
        (.control, UInt32(controlKey), "⌃"), (.option, UInt32(optionKey), "⌥"),
        (.shift, UInt32(shiftKey), "⇧"), (.command, UInt32(cmdKey), "⌘")
    ]

    var rawValue: String {
        if let name = Self.legacy.first(where: { $0.value == self })?.key { return name }
        guard case let .combination(code, modifiers, character) = self else { return "off" }
        return "custom:\(code):\(modifiers):\(character)"
    }

    init?(rawValue: String) {
        if let preset = Self.legacy[rawValue] {
            self = preset
            return
        }
        let fields = rawValue.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        guard fields.count == 4, fields[0] == "custom", let code = UInt32(fields[1]),
              let modifiers = UInt32(fields[2]) else { return nil }
        self.init(code: code, modifiers: modifiers, character: String(fields[3]))
    }

    init?(event: NSEvent) {
        guard event.type == .keyDown, event.keyCode != kVK_Escape,
              let character = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers else { return nil }
        var modifiers: UInt32 = 0
        for (flag, mask, _) in Self.flags where event.modifierFlags.contains(flag) { modifiers |= mask }
        self.init(code: UInt32(event.keyCode), modifiers: modifiers, character: character)
    }

    private init?(code: UInt32, modifiers: UInt32, character: String) {
        // Bare and Shift-only keys must remain available for typing.
        let allowed = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        guard code < 128, code != kVK_Escape, modifiers & ~allowed == 0,
              modifiers & UInt32(controlKey | optionKey | cmdKey) != 0,
              character.count == 1, character != "\0" else { return nil }
        self = .combination(code: code, modifiers: modifiers, character: character)
    }

    var key: (code: UInt32, modifiers: UInt32)? {
        guard case let .combination(code, modifiers, _) = self else { return nil }
        return (code, modifiers)
    }

    func matches(_ other: Shortcut) -> Bool {
        guard let lhs = key, let rhs = other.key else { return self == other }
        return lhs == rhs
    }

    var menuKey: (key: String, modifiers: NSEvent.ModifierFlags)? {
        guard case let .combination(_, modifiers, character) = self else { return nil }
        var flags: NSEvent.ModifierFlags = []
        for (flag, mask, _) in Self.flags where modifiers & mask != 0 { flags.insert(flag) }
        return (character, flags)
    }

    var label: String {
        guard case let .combination(_, modifiers, character) = self else { return L("Off", "关") }
        let prefix = Self.flags.compactMap { modifiers & $0.1 != 0 ? $0.2 : nil }.joined()
        let name: String
        switch character {
        case " ": name = L("Space", "空格")
        case "\r", "\u{3}": name = "↩"
        case "\t": name = "⇥"
        case "\u{7F}", "\u{8}": name = "⌫"
        case "\u{F700}": name = "↑"
        case "\u{F701}": name = "↓"
        case "\u{F702}": name = "←"
        case "\u{F703}": name = "→"
        case "\u{F728}": name = "⌦"
        case "\u{F729}": name = "↖"
        case "\u{F72B}": name = "↘"
        case "\u{F72C}": name = "⇞"
        case "\u{F72D}": name = "⇟"
        case "\u{F704}"..."\u{F717}": name = "F\(character.unicodeScalars.first!.value - 0xF704 + 1)"
        default: name = character.uppercased()
        }
        return prefix + name
    }
}

// MARK: - Global hot key

/// A system-wide keyboard shortcut (Carbon hot keys need no Accessibility
/// permission).
@MainActor
final class GlobalHotKey {
    var action: (() -> Void)?
    private let id: UInt32
    private var ref: EventHotKeyRef?
    private var registered: Shortcut?

    func apply(_ shortcut: Shortcut) -> String? {
        if registered?.matches(shortcut) == true { return nil }
        guard let key = shortcut.key else {
            unregister()
            return nil
        }
        let status = register(keyCode: key.code, modifiers: key.modifiers)
        guard status == noErr else {
            return L("\(shortcut.label) is unavailable (error \(status)). Try another combination.",
                     "\(shortcut.label) 无法注册，可能已被占用（错误 \(status)）。请换一个组合键。")
        }
        registered = shortcut
        return nil
    }

    private static var handlers: [UInt32: GlobalHotKey] = [:]
    private static var installed = false

    init(id: UInt32) {
        self.id = id
    }

    /// - Returns: `noErr`, or why it couldn't be registered.
    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32) -> OSStatus {
        Self.installHandler()
        let hotKeyID = EventHotKeyID(signature: OSType(0x5278_4C74), id: id)   // 'RxLt'
        var newRef: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &newRef)
        guard status == noErr, let newRef else { return status == noErr ? OSStatus(eventInternalErr) : status }
        // Keep the old binding if registration failed.
        unregister()
        ref = newRef
        Self.handlers[id] = self
        return noErr
    }

    func unregister() {
        guard let ref else { return }
        UnregisterEventHotKey(ref)
        self.ref = nil
        registered = nil
        Self.handlers[id] = nil
    }

    fileprivate static func fire(_ id: UInt32) {
        handlers[id]?.action?()
    }

    private static func installHandler() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyPressed, 1, &spec, nil, nil)
    }
}

private func hotKeyPressed(_: EventHandlerCallRef?, _ event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
    )
    guard status == noErr else { return status }
    let id = hotKeyID.id
    DispatchQueue.main.async {
        MainActor.assumeIsolated { GlobalHotKey.fire(id) }
    }
    return noErr
}
