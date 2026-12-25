import Foundation

/// Notices when an agent has replied while work it started still runs.
///
/// The Program Status Protocol (OSC 7501) can say so by state alone: the
/// root record is `done` while records beneath it are `working`. That counts
/// for every agent, and keeps the light on `working`.
///
/// Claude Code mostly leaves its root on `working` instead, because it goes
/// on by itself once that work ends. Until it reports `done`, its `msg` is a
/// stopgap (2.1.357 and 2.1.358). The protocol means `msg` for people, not
/// programs, so delete this part once the states are enough:
///
/// - shells, monitors and the like left: `msg` becomes a count, such as
///   "1 shell, 1 monitor still running";
/// - a background subagent left: `msg` is cleared. During a turn it keeps
///   naming the last step, also between steps.
///
/// Any other message counts as busy, so changed wording costs an alert
/// rather than making a false one.
///
/// Codex says `done` as soon as it has replied and has no records for what
/// it left running: the finished sound covers it. Antigravity stays
/// `working` with nothing in its record to tell the two apart; its screen
/// does (`AntigravityScreen`), for those who let it be read.
public struct BackgroundTurns: Sendable {
    private struct Pane {
        var state: AgentState
        var msg: String?
        /// Replied, with only background work left; nil when unknown.
        var waiting: Bool?
    }

    private var panes: [String: Pane] = [:]

    public init() {}

    /// Takes in every record there is now.
    /// - Parameters:
    ///   - records: one agent per record, as `RexModel.agents` gives.
    ///   - screens: what `AntigravityScreen` just read, by pane; nil while
    ///     screens aren't read at all.
    /// - Returns: the panes (`Agent.id`) whose turn ended since the last
    ///   call with only background work left. A pane seen for the first time
    ///   isn't one: it may have been waiting all along.
    public mutating func update(_ records: [Agent], screens: [String: Bool]? = nil) -> Set<String> {
        var now: [String: Pane] = [:]
        var ended: Set<String> = []
        for (id, pane) in Dictionary(grouping: records, by: \.id) {
            guard let root = pane.first(where: { $0.recordID.isEmpty }) else { continue }
            let before = panes[id]
            let work = pane.filter { !$0.recordID.isEmpty && $0.state == .working }.map(\.recordID)
            let waiting = Self.readsScreen(root)
                ? screens.flatMap { $0[id] ?? Self.unread(before) }
                : Self.isWaiting(root, work: work, before: before)
            now[id] = Pane(state: root.state, msg: root.msg, waiting: waiting)
            guard waiting == true, let before else { continue }
            // Turning `done` is a reply even if it was unknown until then.
            if before.waiting == false || (before.waiting == nil && root.state == .done) { ended.insert(id) }
        }
        panes = now
        return ended
    }

    /// The name Antigravity reports itself under.
    public static let antigravity = "antigravity"

    /// Whether only the screen tells if this root record's agent has replied.
    public static func readsScreen(_ root: Agent) -> Bool {
        root.recordID.isEmpty && root.app == antigravity && root.state == .working
    }

    /// Working with no screen read: as before. A turn starts from `idle`,
    /// `done` or `error`; after `blocked` it may be waiting again.
    private static func unread(_ before: Pane?) -> Bool? {
        guard let before, before.state != .blocked else { return nil }
        return before.state == .working ? before.waiting : false
    }

    /// - Parameter work: the records of the background work still running.
    private static func isWaiting(_ root: Agent, work: [String], before: Pane?) -> Bool {
        switch root.state {
        case .done:
            // Work that starts under an old `done` is no reply.
            guard before?.state == .done else { return !work.isEmpty }
            return before?.waiting == true && !work.isEmpty
        case .working:
            // The stopgap: Claude Code's `msg`.
            guard root.app == "claude-code" else { return false }
            if let msg = root.msg { return countsBackgroundWork(msg) }
            guard work.contains(where: isSubagent), let before, before.state == .working else { return false }
            // Cleared after a step: the turn ended. Cleared after a count:
            // the next one began. Clear already: as before, since the record
            // doesn't change when one of several subagents ends and wakes it.
            return before.msg == nil ? before.waiting == true : before.waiting == false
        case .idle, .blocked, .error:
            return false
        }
    }

    /// Subagents have long hex IDs ("af14dc1a0bc67d179"); shells and
    /// monitors have short ones ("bm0spysp9").
    private static func isSubagent(_ id: String) -> Bool {
        id.count >= 16 && id.allSatisfy(\.isHexDigit)
    }

    /// Whether `msg` is Claude Code's count of what still runs, such as
    /// "2 shells still running" or "1 shell, 1 monitor still running".
    static func countsBackgroundWork(_ msg: String) -> Bool {
        let ending = " still running"
        guard msg.hasSuffix(ending) else { return false }
        return msg.dropLast(ending.count).components(separatedBy: ", ").allSatisfy { part in
            let words = part.split(separator: " ", maxSplits: 1)
            guard words.count == 2, let count = Int(words[0]), count > 0 else { return false }
            return kinds.contains(String(count == 1 ? words[1] : words[1].dropLast(words[1].hasSuffix("s") ? 1 : 0)))
        }
    }

    /// What Claude Code counts, as 2.1.358 names one of each. Shells and
    /// monitors were seen in a record, the others only in the program.
    private static let kinds: Set<String> = [
        "shell", "monitor", "background agent", "MCP task", "Artifact comment monitor",
        "background dynamic workflow", "cloud dynamic workflow",
    ]
}
