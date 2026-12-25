import Foundation

/// Reads from Antigravity's footer whether it has replied. Its status record
/// is `working` until the last background task ends, so only the screen
/// tells (1.6.4):
///
///     esc to cancel       auto · Gemini Hydrogen · low · 1 task(s) · /tasks
///     ? for shortcuts     auto · Gemini Hydrogen · low · 1 task(s) · /tasks
public enum AntigravityScreen {
    /// - Returns: true when it has replied and left tasks or subagents
    ///   running, false while it's busy, nil when the footer says neither (a
    ///   menu is open, or the pane is too narrow for all of it).
    public static func leftWorkRunning(in lines: [String]) -> Bool? {
        guard let footer = lines.lazy.map({ $0.trimmingCharacters(in: .whitespaces) }).last(where: { !$0.isEmpty })
        else { return nil }
        if footer.hasPrefix("esc to cancel") { return false }
        guard footer.hasPrefix("? for shortcuts"),
              footer.hasSuffix(" · /tasks") || footer.hasSuffix(" · /agents") else { return nil }
        return true
    }
}
