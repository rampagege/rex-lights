import Foundation

/// A program's state as reported through the Program Status Protocol (OSC 7501).
public enum AgentState: String, Sendable, CaseIterable {
    case idle, working, done, blocked, error
}

/// What a `blocked` program is waiting for.
public enum BlockedKind: String, Sendable {
    case permission, question, auth
}

/// One OSC 7501 record held by a terminal. `id` is empty for the root record.
public struct StatusRecord: Sendable, Equatable {
    public var id: String
    public var state: AgentState
    public var app: String?
    public var title: String?
    public var msg: String?
    public var kind: BlockedKind?
    public var progress: Int?
    public var updatedAt: Date?

    public init(
        id: String = "",
        state: AgentState,
        app: String? = nil,
        title: String? = nil,
        msg: String? = nil,
        kind: BlockedKind? = nil,
        progress: Int? = nil,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.state = state
        self.app = app
        self.title = title
        self.msg = msg
        self.kind = kind
        self.progress = progress
        self.updatedAt = updatedAt
    }
}

public struct SessionInfo: Sendable, Equatable {
    public var id: String
    public var label: String?
    /// Position in `session.list`, used to keep lights in a stable order.
    public var order: Int

    public init(id: String, label: String?, order: Int) {
        self.id = id
        self.label = label
        self.order = order
    }
}

public struct WindowInfo: Sendable, Equatable {
    public var id: String
    public var label: String?
    /// One-based tab position inside its session.
    public var index: Int

    public init(id: String, label: String?, index: Int) {
        self.id = id
        self.label = label
        self.index = index
    }
}

public struct BlockInfo: Sendable, Equatable {
    public var id: String
    public var sessionID: String
    public var windowID: String?
    public var terminalTitle: String?
    public var records: [String: StatusRecord]
    /// The terminal's working directory, as its shell reported it.
    public var directory: String?

    public init(
        id: String,
        sessionID: String,
        windowID: String? = nil,
        terminalTitle: String? = nil,
        records: [String: StatusRecord] = [:],
        directory: String? = nil
    ) {
        self.id = id
        self.sessionID = sessionID
        self.windowID = windowID
        self.terminalTitle = terminalTitle
        self.records = records
        self.directory = directory
    }
}

public struct RexSnapshot: Sendable, Equatable {
    public var sessions: [SessionInfo]
    public var windows: [WindowInfo]
    public var blocks: [BlockInfo]

    public init(sessions: [SessionInfo], windows: [WindowInfo], blocks: [BlockInfo]) {
        self.sessions = sessions
        self.windows = windows
        self.blocks = blocks
    }
}

/// The subset of `rex events --all --json` that matters to the lights.
public enum RexEvent: Sendable, Equatable {
    case statusChanged(sessionID: String, blockID: String, record: StatusRecord)
    case statusRemoved(sessionID: String, blockID: String, ids: [String])
    case titleChanged(sessionID: String, blockID: String, title: String)
    case blockClosed(sessionID: String, blockID: String)
    case activeWindowChanged(sessionID: String, windowID: String)
    /// A client resized the terminal, which Rex.app does whenever it puts a
    /// terminal on screen (tab switch or session switch).
    case blockShown(sessionID: String, blockID: String)
    /// A tab was closed in, moved out of or moved into a session. Rex then
    /// picks that session's active tab by itself, so the
    /// `activeWindowChanged` that follows isn't someone switching tabs.
    case windowsChanged(sessionID: String)
    /// Sessions, windows or layout changed; a fresh snapshot is needed.
    case structural
    case ignored
}

/// An ID from a Rex server is only meaningful on that host.
public struct RexKey: Hashable, Sendable {
    public let host: String?
    public let id: String

    public init(host: String?, id: String) {
        self.host = host
        self.id = id
    }
}

/// One light: a terminal and the status records it holds. `RexModel` makes
/// one per record; `oneLightPerPane` folds a terminal's records into one.
public struct Agent: Identifiable, Sendable, Equatable {
    /// The terminal, unique across hosts: an agent on another machine carries
    /// its host. The same whichever record leads the light.
    public var id: String { (host.map { "\($0)/" } ?? "") + blockID }
    public var sessionKey: RexKey { RexKey(host: host, id: sessionID) }
    public var windowKey: RexKey? { windowID.map { RexKey(host: host, id: $0) } }
    public var paneKey: RexKey { RexKey(host: host, id: blockID) }

    /// The Rex host it runs on, as `rex hosts` labels it; nil for this Mac.
    public var host: String?
    public var sessionID: String
    public var sessionLabel: String
    public var windowID: String?
    public var windowIndex: Int?
    public var blockID: String
    public var recordID: String
    public var state: AgentState
    public var app: String?
    public var title: String
    public var msg: String?
    public var kind: BlockedKind?
    public var progress: Int?
    public var updatedAt: Date?

    /// The terminal's working directory, when its shell reports it.
    public var directory: String?

    /// Codex is waiting for answers while it goes on working. Its questions
    /// aren't on screen until they're opened (`QueuedQuestions`), and its
    /// input box starts a new message instead of answering them.
    public var asksWhileWorking = false

    /// The terminal's other records, such as agents Claude Code runs in the
    /// background. Empty for most terminals.
    public var background: [BackgroundAgent] = []

    /// The newest `updatedAt` among all the terminal's records: looking at
    /// the light sees every one of them.
    public var newestUpdate: Date?

    /// The session's name, with the host when it isn't this Mac.
    public var sessionName: String { host.map { "\(sessionLabel) · \($0)" } ?? sessionLabel }

    /// The folder it works in, by name ("rex-lights"); nil when unknown or
    /// a home folder, which says nothing about the project.
    public var project: String? {
        guard let directory, directory.hasPrefix("/") else { return nil }
        let parts = directory.split(separator: "/")
        if parts.isEmpty || parts == ["root"] { return nil }
        if parts.count <= 2, ["Users", "home"].contains(parts[0]) { return nil }
        return parts.last.map(String.init)
    }

    /// The project, unless the session is already named after it.
    public var projectBesidesSession: String? {
        guard let project, project.caseInsensitiveCompare(sessionLabel) != .orderedSame else { return nil }
        return project
    }

    public init(
        sessionID: String,
        sessionLabel: String,
        windowID: String?,
        windowIndex: Int?,
        blockID: String,
        recordID: String,
        state: AgentState,
        app: String?,
        title: String,
        msg: String?,
        kind: BlockedKind?,
        progress: Int?,
        updatedAt: Date?,
        host: String? = nil,
        directory: String? = nil
    ) {
        self.host = host
        self.directory = directory
        self.sessionID = sessionID
        self.sessionLabel = sessionLabel
        self.windowID = windowID
        self.windowIndex = windowIndex
        self.blockID = blockID
        self.recordID = recordID
        self.state = state
        self.app = app
        self.title = title
        self.msg = msg
        self.kind = kind
        self.progress = progress
        self.updatedAt = updatedAt
        self.newestUpdate = updatedAt
    }

    /// One light per terminal. A terminal can hold several records: Claude
    /// Code adds one for each agent it runs in the background, beside its
    /// root record (id ""). The light takes its state from the most urgent
    /// record (the root on a tie) and its name from the root; the others are
    /// listed in `background`. Order is kept.
    /// - Parameter records: one agent per record, as `RexModel.agents` gives.
    public static func oneLightPerPane(_ records: [Agent], signal: (Agent) -> Signal) -> [Agent] {
        var order: [String] = []
        var panes: [String: [Agent]] = [:]
        for record in records {
            if panes[record.id] == nil { order.append(record.id) }
            panes[record.id, default: []].append(record)
        }
        return order.compactMap { id in
            guard let pane = panes[id], let first = pane.first else { return nil }
            guard pane.count > 1 else { return first }
            let signals = pane.map(signal)
            // min(by:) keeps the first of equals: then the record order decides.
            let lead = pane.indices.min { a, b in
                if signals[a] != signals[b] { return signals[a] < signals[b] }
                return pane[a].recordID.isEmpty && !pane[b].recordID.isEmpty
            } ?? 0
            let namer = pane.first { $0.recordID.isEmpty } ?? pane[lead]
            var light = pane[lead]
            light.title = namer.title
            light.background = pane.indices
                .filter { pane[$0].recordID != namer.recordID }
                .map { BackgroundAgent(pane[$0], signal: signals[$0]) }
            light.newestUpdate = pane.compactMap(\.updatedAt).max()
            return light
        }
    }
}

/// Another record in a light's terminal, such as a background agent.
public struct BackgroundAgent: Sendable, Equatable {
    public var title: String
    public var state: AgentState
    public var kind: BlockedKind?
    public var progress: Int?
    public var updatedAt: Date?
    /// What it would show as a light of its own.
    public var signal: Signal

    public init(_ record: Agent, signal: Signal) {
        title = record.title
        state = record.state
        kind = record.kind
        progress = record.progress
        updatedAt = record.updatedAt
        self.signal = signal
    }
}
