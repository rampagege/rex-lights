import Foundation

/// Everything known about the Rex server's program status records.
///
/// Built from a snapshot and kept current by events.
public struct RexModel: Sendable, Equatable {
    public private(set) var sessions: [String: SessionInfo] = [:]
    public private(set) var windows: [String: WindowInfo] = [:]
    public private(set) var blocks: [String: BlockInfo] = [:]

    public init() {}

    /// Replaces the model with a snapshot, keeping any record an event has
    /// already made newer than the snapshot's copy of it.
    public mutating func apply(snapshot: RexSnapshot) {
        var newBlocks: [String: BlockInfo] = [:]
        for var block in snapshot.blocks {
            if let old = blocks[block.id] {
                for (rid, oldRecord) in old.records {
                    if let fresh = block.records[rid],
                       let oldAt = oldRecord.updatedAt, let freshAt = fresh.updatedAt,
                       oldAt > freshAt {
                        block.records[rid] = oldRecord
                    }
                }
            }
            newBlocks[block.id] = block
        }
        sessions = Dictionary(snapshot.sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        windows = Dictionary(snapshot.windows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        blocks = newBlocks
    }

    /// Applies a snapshot, then the events that arrived while it was being
    /// taken: it may have read a terminal before they happened, and without
    /// them a record added meanwhile would vanish and a removed one return.
    /// It may also have read one after: an update older than the record the
    /// snapshot holds is skipped, as `apply(_:)` skips any, and that holds
    /// for the whole batch. A record removed and added again meanwhile has
    /// lost the copy to compare with, so the snapshot's copy is kept apart
    /// and wins over an older one at the end.
    /// - Returns: `true` when an event still refers to something the
    ///   snapshot lacks and another snapshot should be fetched.
    @discardableResult
    public mutating func apply(snapshot: RexSnapshot, replaying events: [RexEvent]) -> Bool {
        apply(snapshot: snapshot)
        let read = blocks
        var missing = false
        for event in events where apply(event) { missing = true }
        for (blockID, block) in read {
            for (id, seen) in block.records {
                guard let now = blocks[blockID]?.records[id],
                      let nowAt = now.updatedAt, let seenAt = seen.updatedAt, seenAt > nowAt
                else { continue }
                blocks[blockID]?.records[id] = seen
            }
        }
        return missing
    }

    /// Whether an event changes the records, titles or terminals the model
    /// holds (the ones worth replaying over a snapshot).
    public static func changes(_ event: RexEvent) -> Bool {
        switch event {
        case .statusChanged, .statusRemoved, .titleChanged, .blockClosed: return true
        case .structural, .windowsChanged, .activeWindowChanged, .blockShown, .ignored: return false
        }
    }

    public mutating func clear() {
        sessions = [:]
        windows = [:]
        blocks = [:]
    }

    /// Applies an event.
    /// - Returns: `true` when the event refers to something the model doesn't
    ///   know yet and a fresh snapshot should be fetched.
    @discardableResult
    public mutating func apply(_ event: RexEvent) -> Bool {
        switch event {
        case let .statusChanged(sessionID, blockID, record):
            // Older than the copy held: a snapshot read a newer one first,
            // and this update arrived (or is replayed) after it.
            if let held = blocks[blockID]?.records[record.id],
               let heldAt = held.updatedAt, let at = record.updatedAt, heldAt > at {
                return sessions[sessionID] == nil
            }
            var needsSnapshot = false
            if blocks[blockID] == nil {
                blocks[blockID] = BlockInfo(id: blockID, sessionID: sessionID)
                needsSnapshot = true
            }
            blocks[blockID]?.records[record.id] = record
            return needsSnapshot || sessions[sessionID] == nil

        case let .statusRemoved(_, blockID, ids):
            guard var block = blocks[blockID] else { return false }
            for id in ids {
                block.records[id] = nil
                if !id.isEmpty {
                    // Clearing a record clears every record beneath it.
                    for key in block.records.keys where key.hasPrefix(id + "/") {
                        block.records[key] = nil
                    }
                }
            }
            blocks[blockID] = block
            return false

        case let .titleChanged(_, blockID, title):
            guard blocks[blockID] != nil else { return true }
            blocks[blockID]?.terminalTitle = title.isEmpty ? nil : title
            return false

        case let .blockClosed(_, blockID):
            blocks[blockID] = nil
            return false

        case .structural, .windowsChanged:
            return true

        case .activeWindowChanged, .blockShown, .ignored:
            return false
        }
    }

    /// The tab a terminal that Rex reports in `sessionID` is in, or nil when
    /// the model has it in another session: its tab was just moved, and the
    /// tab on record is the one it left.
    public func shownWindow(sessionID: String, blockID: String) -> String? {
        guard let block = blocks[blockID], block.sessionID == sessionID else { return nil }
        return block.windowID
    }

    /// Every record as a light, in a stable order: by session, then by block
    /// (block IDs are time-ordered UUIDv7s), then by record id.
    /// - Parameter host: the Rex host this model mirrors; nil for this Mac.
    public func agents(host: String? = nil) -> [Agent] {
        let orderedBlocks = blocks.values.sorted { a, b in
            let oa = sessions[a.sessionID]?.order ?? Int.max
            let ob = sessions[b.sessionID]?.order ?? Int.max
            if oa != ob { return oa < ob }
            if a.sessionID != b.sessionID { return a.sessionID < b.sessionID }
            return a.id < b.id
        }

        var result: [Agent] = []
        for block in orderedBlocks {
            let session = sessions[block.sessionID]
            let window = block.windowID.flatMap { windows[$0] }
            let sessionLabel = session?.label ?? "Session"
            for var record in block.records.values.sorted(by: { $0.id < $1.id }) {
                var terminalTitle = block.terminalTitle
                var asksWhileWorking = false
                if record.id.isEmpty, record.app == "codex",
                   let rest = RexParser.codexActionRequired(terminalTitle) {
                    terminalTitle = rest
                    // Codex can ask questions while it goes on working; its
                    // record then stays `working` and only the title tells.
                    if record.state != .blocked {
                        record.state = .blocked
                        record.kind = .question
                        asksWhileWorking = true
                    }
                }
                let title = RexParser.cleanTitle(record.title)
                    ?? (record.id.isEmpty ? RexParser.cleanTitle(terminalTitle) : record.id)
                    ?? sessionLabel
                var agent = Agent(
                    sessionID: block.sessionID,
                    sessionLabel: sessionLabel,
                    windowID: block.windowID,
                    windowIndex: window?.index,
                    blockID: block.id,
                    recordID: record.id,
                    state: record.state,
                    app: record.app,
                    title: title,
                    msg: record.msg,
                    kind: record.kind,
                    progress: record.progress,
                    updatedAt: record.updatedAt,
                    host: host,
                    directory: block.directory
                )
                agent.asksWhileWorking = asksWhileWorking
                result.append(agent)
            }
        }
        return result
    }
}
