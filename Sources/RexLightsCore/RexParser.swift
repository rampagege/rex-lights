import Foundation

/// Decodes the JSON that the `rex` CLI prints.
public enum RexParser {
    // MARK: Events

    /// Parses one line of `rex events --all --json`.
    public static func parseEvent(_ data: Data) -> RexEvent {
        guard
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let type = obj["type"] as? String
        else { return .ignored }
        let payload = obj["payload"] as? [String: Any] ?? [:]

        guard type == "session_event" else {
            switch type {
            case "session_created", "session_destroyed":
                return .structural
            default:
                // client_joined/left/changed, keymap, hosts, tailscale...
                return .ignored
            }
        }

        guard
            let sessionID = payload["session_id"] as? String,
            let event = payload["event"] as? [String: Any],
            let eventType = event["type"] as? String
        else { return .ignored }
        let eventPayload = event["payload"] as? [String: Any] ?? [:]

        switch eventType {
        case "block_event":
            return parseBlockEvent(sessionID: sessionID, eventPayload)
        case "block_closed":
            guard let blockID = eventPayload["block_id"] as? String else { return .ignored }
            return .blockClosed(sessionID: sessionID, blockID: blockID)
        case "active_window_changed":
            guard let windowID = eventPayload["window_id"] as? String else { return .ignored }
            return .activeWindowChanged(sessionID: sessionID, windowID: windowID)
        case "window_created", "window_closed":
            return .windowsChanged(sessionID: sessionID)
        case "block_created", "window_label_changed", "session_label_changed", "session_view_changed":
            return .structural
        default:
            // client_connected/disconnected etc. Ignoring client events matters:
            // every CLI call we make connects a client.
            return .ignored
        }
    }

    private static func parseBlockEvent(sessionID: String, _ payload: [String: Any]) -> RexEvent {
        guard
            let blockID = payload["block_id"] as? String,
            let name = payload["name"] as? String
        else { return .ignored }
        let body = payload["payload"] as? [String: Any] ?? [:]

        switch name {
        case "program_status_changed":
            guard
                let recordDict = body["record"] as? [String: Any],
                let record = parseRecord(recordDict, id: body["id"] as? String)
            else { return .ignored }
            return .statusChanged(sessionID: sessionID, blockID: blockID, record: record)
        case "program_status_removed":
            let ids = body["ids"] as? [String] ?? []
            return .statusRemoved(sessionID: sessionID, blockID: blockID, ids: ids)
        case "title_changed":
            return .titleChanged(sessionID: sessionID, blockID: blockID, title: body["title"] as? String ?? "")
        case "size_changed":
            return .blockShown(sessionID: sessionID, blockID: blockID)
        default:
            return .ignored
        }
    }

    // MARK: Hosts

    /// The other machines' labels from `rex hosts --json`, each once, in order.
    /// This Mac (`home`) and hosts without a label are left out.
    public static func parseHosts(_ data: Data) throws -> [String] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SnapshotError.malformed
        }
        var labels: [String] = []
        for entry in objects(obj["hosts"]) {
            guard let host = entry["host"] as? [String: Any],
                  let label = (host["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !label.isEmpty, !labels.contains(label)
            else { continue }
            labels.append(label)
        }
        return labels
    }

    // MARK: Snapshot

    public enum SnapshotError: Error {
        case malformed
    }

    /// Parses the output of `RexScripts.snapshot` run with `rex do - --json`.
    public static func parseSnapshot(_ data: Data) throws -> RexSnapshot {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SnapshotError.malformed
        }
        var sessions: [SessionInfo] = []
        var windows: [WindowInfo] = []
        var blocks: [BlockInfo] = []

        for (order, s) in objects(obj["sessions"]).enumerated() {
            guard let sessionID = s["session_id"] as? String else { continue }
            sessions.append(SessionInfo(id: sessionID, label: nonEmpty(s["label"] as? String), order: order))

            for w in objects(s["windows"]) {
                guard let windowID = w["window_id"] as? String else { continue }
                windows.append(WindowInfo(
                    id: windowID,
                    label: nonEmpty(w["label"] as? String),
                    index: (w["index"] as? Int) ?? 0
                ))
            }

            for b in objects(s["blocks"]) {
                guard let blockID = b["block_id"] as? String else { continue }
                var records: [String: StatusRecord] = [:]
                for r in objects(b["records"]) {
                    if let record = parseRecord(r, id: nil) { records[record.id] = record }
                }
                blocks.append(BlockInfo(
                    id: blockID,
                    sessionID: sessionID,
                    windowID: b["window_id"] as? String,
                    terminalTitle: nonEmpty(b["title"] as? String),
                    records: records,
                    directory: directory(fromPWD: b["pwd"] as? String)
                ))
            }
        }
        return RexSnapshot(sessions: sessions, windows: windows, blocks: blocks)
    }

    // MARK: Input

    /// What `RexScripts.input` did.
    public enum InputResult: String, Sendable {
        case sent
        /// The record's process isn't the one in front; nothing was typed.
        case notInFront = "not_in_front"
        /// Another process than the one answered is in front; nothing was typed.
        case changed
    }

    /// Parses the output of `RexScripts.input` run with `rex do - --json`.
    public static func parseInputResult(_ data: Data) -> InputResult? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = obj["result"] as? String else { return nil }
        return InputResult(rawValue: result)
    }

    // MARK: Screens

    /// Parses the output of `RexScripts.screens` run with `rex do - --json`:
    /// each terminal's screen, by block ID. Terminals that couldn't be read
    /// (closed meanwhile) are left out.
    public static func parseScreens(_ data: Data) throws -> [String: TerminalScreen] {
        let obj = try JSONSerialization.jsonObject(with: data)
        let entries = (obj as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
        var result: [String: TerminalScreen] = [:]
        for entry in entries {
            guard let blockID = entry["block_id"] as? String, let html = entry["html"] as? String else { continue }
            result[blockID] = TerminalScreen(
                html: html,
                columns: entry["columns"] as? Int ?? 80,
                rows: entry["rows"] as? Int ?? 0,
                partial: entry["partial"] as? Bool ?? false,
                foregroundPID: entry["foreground_pid"] as? Int,
                owners: owners(entry["owners"])
            )
        }
        return result
    }

    /// `[{ id, pid }]` as the screens script lists them; an empty list may
    /// arrive as `{}`.
    private static func owners(_ value: Any?) -> [String: Int] {
        var owners: [String: Int] = [:]
        for item in (value as? [Any]) ?? [] {
            guard let item = item as? [String: Any], let pid = item["pid"] as? Int else { continue }
            owners[item["id"] as? String ?? ""] = pid
        }
        return owners
    }

    // MARK: Records

    static func parseRecord(_ dict: [String: Any], id fallbackID: String?) -> StatusRecord? {
        guard
            let stateRaw = dict["state"] as? String,
            let state = AgentState(rawValue: stateRaw)
        else { return nil }
        let id = (dict["id"] as? String) ?? fallbackID ?? ""
        let progress = (dict["progress"] as? Int).flatMap { (0...100).contains($0) ? $0 : nil }
        return StatusRecord(
            id: id,
            state: state,
            app: nonEmpty(dict["effective_app"] as? String) ?? nonEmpty(dict["app"] as? String),
            title: nonEmpty(dict["title"] as? String),
            msg: nonEmpty(dict["msg"] as? String),
            kind: (dict["kind"] as? String).flatMap(BlockedKind.init(rawValue:)),
            progress: state == .working || state == .blocked ? progress : nil,
            updatedAt: (dict["updated_at"] as? String).flatMap(parseDate)
        )
    }

    /// Parses RFC 3339 timestamps such as `2026-11-30T22:33:55.308144+08:00`,
    /// keeping all of the fraction: Rex sends microseconds, and two updates
    /// within one millisecond are told apart by them (ISO8601DateFormatter
    /// keeps milliseconds at most).
    public static func parseDate(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard
            let dot = string.firstIndex(of: "."),
            let zone = string[dot...].firstIndex(where: { "+-Zz".contains($0) })
        else { return formatter.date(from: string) }
        let digits = string[string.index(after: dot)..<zone]
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let fraction = Double("0." + digits),
              let whole = formatter.date(from: String(string[..<dot]) + String(string[zone...]))
        else { return nil }
        return whole.addingTimeInterval(fraction)
    }

    // MARK: Helpers

    /// Lua encodes an empty table as `{}`, so an empty list may arrive as an object.
    private static func objects(_ value: Any?) -> [[String: Any]] {
        (value as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    /// A path from a terminal's `pwd` ("file://host/Users/me/code/app", or a
    /// plain path).
    public static func directory(fromPWD pwd: String?) -> String? {
        guard let pwd, !pwd.isEmpty else { return nil }
        if pwd.hasPrefix("/") { return pwd }
        guard let url = URL(string: pwd), url.scheme == "file", !url.path.isEmpty else { return nil }
        return url.path
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return s
    }

    /// Codex puts "[ ! ] Action Required" in front of its terminal title,
    /// blinking with "[ . ] Action Required", while it waits for the user.
    /// - Returns: the title after that mark, or nil without one.
    static func codexActionRequired(_ title: String?) -> String? {
        guard let title else { return nil }
        for mark in ["[ ! ] Action Required", "[ . ] Action Required"] where title.hasPrefix(mark) {
            return String(title.dropFirst(mark.count))
        }
        return nil
    }

    /// Strips the spinner and status glyphs that agents put in front of
    /// terminal titles, e.g. "✳ Fix login" or "⠂ Fix login".
    public static func cleanTitle(_ title: String?) -> String? {
        guard let title else { return nil }
        let scalars = title.unicodeScalars.drop { scalar in
            !(scalar.properties.isAlphabetic || scalar.properties.numericType != nil)
        }
        let cleaned = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
