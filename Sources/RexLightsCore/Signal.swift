import Foundation

/// What a light shows. Lower raw value = more urgent.
public enum Signal: Int, Sendable, Comparable, CaseIterable {
    /// Blocked: waiting on permission, an answer, or a login.
    case needsYou = 0
    /// Failed and stopped, not yet looked at.
    case failed
    /// Running.
    case working
    /// Finished recently and not yet looked at.
    case finished
    /// Idle, or a finished/failed result that has been seen or has gone stale.
    case resting

    public static func < (lhs: Signal, rhs: Signal) -> Bool { lhs.rawValue < rhs.rawValue }

    public var isUnseenResult: Bool { self == .finished || self == .failed }

    /// Stable name for persisting a chosen signal in UserDefaults.
    public var storageKey: String {
        switch self {
        case .needsYou: return "needsYou"
        case .failed: return "failed"
        case .working: return "working"
        case .finished: return "finished"
        case .resting: return "resting"
        }
    }

    public init?(storageKey: String) {
        switch storageKey {
        case "needsYou": self = .needsYou
        case "failed": self = .failed
        case "working": self = .working
        case "finished": self = .finished
        case "resting": self = .resting
        default: return nil
        }
    }
}

/// Turns a record's state into a signal, fading old `done`/`error` results.
///
/// The protocol keeps `done` and `error` records until the terminal decides to
/// drop them, so a result from days ago would otherwise glow forever.
public struct SignalPolicy: Sendable {
    public var freshDone: TimeInterval
    public var freshError: TimeInterval

    public init(freshDone: TimeInterval = 30 * 60, freshError: TimeInterval = 2 * 60 * 60) {
        self.freshDone = freshDone
        self.freshError = freshError
    }

    /// - Parameter acknowledgedAt: the `updatedAt` of the record the user last
    ///   looked at for this agent. A record no newer than that counts as seen.
    public func signal(for agent: Agent, now: Date, acknowledgedAt: Date?) -> Signal {
        switch agent.state {
        case .blocked:
            return .needsYou
        case .working:
            return .working
        case .idle:
            return .resting
        case .done:
            return isUnseen(agent, now: now, acknowledgedAt: acknowledgedAt, window: freshDone) ? .finished : .resting
        case .error:
            return isUnseen(agent, now: now, acknowledgedAt: acknowledgedAt, window: freshError) ? .failed : .resting
        }
    }

    private func isUnseen(_ agent: Agent, now: Date, acknowledgedAt: Date?, window: TimeInterval) -> Bool {
        guard let updated = agent.updatedAt else {
            // No timestamp: fresh unless explicitly acknowledged.
            return acknowledgedAt == nil
        }
        if let ack = acknowledgedAt, updated <= ack { return false }
        return now.timeIntervalSince(updated) < window
    }
}

/// Tells someone switching tabs from Rex choosing a session's active tab
/// itself, which it does right after a tab closes or moves to another
/// session, whether or not anyone is looking at that session. Only the
/// first counts as looking at the tab.
public struct TabSwitchFilter: Sendable {
    /// How long after a tab leaves or arrives an active-tab change is Rex's.
    public static let quietPeriod: TimeInterval = 1

    private var windowsChangedAt: [String: Date] = [:]

    public init() {}

    public mutating func windowsChanged(sessionID: String, at date: Date) {
        windowsChangedAt[sessionID] = date
    }

    public func isPersonSwitching(sessionID: String, at date: Date) -> Bool {
        guard let changed = windowsChangedAt[sessionID] else { return true }
        return date.timeIntervalSince(changed) >= Self.quietPeriod
    }
}

/// Decides when a result counts as seen without the user clicking it.
public enum SeenRules {
    /// Whether the user is looking right at an agent's tab.
    public static func isWatched(_ agent: Agent, visibleWindow: RexKey?, rexIsFrontmost: Bool) -> Bool {
        guard rexIsFrontmost, let visibleWindow else { return false }
        return agent.windowKey == visibleWindow
    }

    /// Finished or failed agents in the tab on screen count as seen while
    /// Rex is the frontmost app: the user is looking right at them.
    public static func seen(agents: [Agent], visibleWindow: RexKey?, rexIsFrontmost: Bool) -> [Agent] {
        agents.filter {
            ($0.state == .done || $0.state == .error)
                && isWatched($0, visibleWindow: visibleWindow, rexIsFrontmost: rexIsFrontmost)
        }
    }
}
