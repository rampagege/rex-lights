/// A terminal to read the screen of.
public struct ScreenTarget: Hashable, Sendable {
    public var sessionID: String
    public var blockID: String
    /// The Rex host it's on (passed to `rex -S`); nil for this Mac.
    public var host: String?

    public init(sessionID: String, blockID: String, host: String? = nil) {
        self.sessionID = sessionID
        self.blockID = blockID
        self.host = host
    }

    public var paneKey: RexKey { RexKey(host: host, id: blockID) }

    /// Rex IDs look like `block:01a22a6d-…`. Anything else is refused before
    /// it gets near a script or a command line.
    public var isValid: Bool {
        if let host, host.isEmpty || host.count > 128 || host.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            return false
        }
        return [sessionID, blockID].allSatisfy { id in
            !id.isEmpty && id.count < 128 && id.unicodeScalars.allSatisfy { s in
                s.isASCII && (s.properties.isAlphabetic || ("0"..."9").contains(s) || s == ":" || s == "-" || s == "_")
            }
        }
    }
}

/// What to type into a terminal: key presses, or text.
public enum TerminalInput: Sendable, Equatable {
    /// Keys by `rex send-key` name: enter, up, down, shift+left.
    case keys([String])
    case text(String)
}

/// Lua scripts run with `rex do -`.
public enum RexScripts {
    /// The keys `input` can press, as Rex's key event names them.
    static let keyCodes: [String: (key: String, mods: String)] = [
        "enter": ("enter", ""), "up": ("arrow_up", ""), "down": ("arrow_down", ""), "shift+left": ("arrow_left", "shift"),
    ]

    /// Types `input` into a terminal only if the process that reported
    /// `record` is in front and is `owner`, the one the person answered.
    /// Rex can't make a write depend on a process, so the check and the
    /// write happen in one script, back to back on one connection, instead
    /// of in two `rex` runs with time between them. Run with
    /// `rex do - --json`; parse with `RexParser.parseInputResult`.
    /// - Returns: nil for a target, key or text that can't go into a script.
    public static func input(_ input: TerminalInput, to target: ScreenTarget, record: String, owner: Int) -> String? {
        guard target.isValid else { return nil }
        let send: String
        switch input {
        case let .keys(keys):
            let codes = keys.compactMap { keyCodes[$0] }
            guard !codes.isEmpty, codes.count == keys.count else { return nil }
            send = codes.map { "key(\(lua($0.key)), \(lua($0.mods)))" }.joined(separator: "\n")
        case let .text(text):
            guard !text.isEmpty else { return nil }
            send = "m(\"write\", { data = \(lua(text)) })"
        }
        return """
        local s, b = \(lua(target.sessionID)), \(lua(target.blockID))
        local record, owner = \(lua(record)), \(owner)
        pcall(rex.call, "session.attach", { session_id = s })
        local function m(method, args)
          return rex.call("block.method", { session_id = s, block_id = b, method = method, args = args })
        end
        local function key(name, mods)
          for _, action in ipairs({ "press", "release" }) do
            rex.call("block.event", { session_id = s, block_id = b,
              event = { type = "key", payload = { key = name, mods = mods, action = action } } })
          end
        end
        local p = m("process", nil)
        local front = p and p.foreground and p.foreground.pid
        local holder
        for _, r in ipairs((m("program_status", nil) or {}).records or {}) do
          if (r.id or "") == record and r.owner then holder = r.owner.pid end
        end
        if front == nil or holder ~= front then return { result = "not_in_front" } end
        if front ~= owner then return { result = "changed" } end
        \(send)
        return { result = "sent" }
        """
    }

    /// A Lua string literal holding exactly `text`: anything but plain
    /// ASCII is written as decimal byte escapes.
    static func lua(_ text: String) -> String {
        var out = "\""
        for byte in text.utf8 {
            if (0x20...0x7E).contains(byte), byte != UInt8(ascii: "\""), byte != UInt8(ascii: "\\") {
                out.append(Character(UnicodeScalar(byte)))
            } else {
                out += String(format: "\\%03d", byte)
            }
        }
        return out + "\""
    }

    /// Reads what each terminal shows, as HTML, in one process. Run with
    /// `rex do - --json`; parse with `RexParser.parseScreens`.
    ///
    /// `format` returns the scrollback too, so a long one is cut to its last
    /// `limit` bytes (read with `blob_read`); the screen is its last `rows`
    /// lines. The export is ASCII (other text is entities), so any byte
    /// offset is a safe place to start.
    /// - Parameter onlyWorking: read a terminal only while the program in
    ///   front is this app and its root record says `working`; others are
    ///   left out, their screens unread. Checked again after the read, and
    ///   a screen another program may have drawn on isn't returned.
    public static func screens(_ targets: [ScreenTarget], onlyWorking app: String? = nil, limit: Int = 200_000) -> String {
        let list = targets.filter(\.isValid)
            .map { #"{ s = "\#($0.sessionID)", b = "\#($0.blockID)" }"# }
            .joined(separator: ",\n  ")
        return """
        local targets = {
          \(list)
        }
        local limit = \(limit)
        local app = \(app.map(lua) ?? "nil")
        local attached = {}
        local out = {}
        local function call(t, method, args)
          local ok, r = pcall(rex.call, "block.method", { session_id = t.s, block_id = t.b, method = method, args = args })
          if ok then return r end
          return nil
        end
        local function wanted(t)
          if not app then return true end
          local p = call(t, "process", nil)
          local front = p and p.foreground and p.foreground.pid
          if not front then return false end
          for _, r in ipairs((call(t, "program_status", nil) or {}).records or {}) do
            if (r.id or "") == "" then
              return (r.effective_app or r.app) == app and r.state == "working"
                and r.owner ~= nil and r.owner.pid == front
            end
          end
          return false
        end
        for _, t in ipairs(targets) do
          if not attached[t.s] then
            pcall(rex.call, "session.attach", { session_id = t.s })
            attached[t.s] = true
          end
          if wanted(t) then
            local size = call(t, "size", nil)
            -- Enough bytes for a full screen of styled text, not the whole scrollback.
            local lim = limit
            if size and size.rows and size.columns then
              lim = math.min(limit, math.max(40000, size.rows * size.columns * 24))
            end
            local f = call(t, "format", { format = "html", trim = true, max_bytes = lim })
            local entry = { block_id = t.b }
            if size then
              entry.rows = size.rows
              entry.columns = size.columns
            end
            local p = call(t, "process", nil)
            if p and p.foreground then entry.foreground_pid = p.foreground.pid end
            local st = call(t, "program_status", nil)
            -- Which process reported each record: keys go to a record's agent
            -- only while that process is the one in front.
            local owners = {}
            for _, r in ipairs((st and st.records) or {}) do
              if r.owner and r.owner.pid then table.insert(owners, { id = r.id or "", pid = r.owner.pid }) end
            end
            entry.owners = owners
            if f then
              if f.id and f.total and f.total > lim then
                local offset = f.total - lim
                local parts = {}
                local guard = 0
                while offset < f.total and guard < 32 do
                  guard = guard + 1
                  local r = call(t, "blob_read", { id = f.id, offset = offset, max_bytes = 983040 })
                  if not r or not r.data or #r.data == 0 then break end
                  table.insert(parts, r.data)
                  offset = offset + #r.data
                end
                entry.html = table.concat(parts)
                entry.partial = true
              else
                entry.html = f.content
              end
            end
            if wanted(t) then table.insert(out, entry) end
          end
        end
        return out
        """
    }

    /// Collects every session, window and terminal's program status records in
    /// one process. Run with `rex do - --json`; parse with
    /// `RexParser.parseSnapshot`.
    ///
    /// A script can only call methods in sessions it is attached to, so it
    /// attaches to each one first. A session or terminal that closes while
    /// the script runs is left out instead of failing the whole snapshot.
    public static let snapshot = #"""
    local out = { sessions = {} }
    local function call(method, args)
      local ok, r = pcall(rex.call, method, args)
      if ok then return r, true end
      return nil, false
    end
    local function block(s, b, method)
      return call("block.method", { session_id = s.session_id, block_id = b.block_id, method = method })
    end
    local list = rex.call("session.list") or {}
    for _, s in ipairs(list.sessions or {}) do
      call("session.attach", { session_id = s.session_id })
      local view, viewed = call("session.view", { session_id = s.session_id })
      local blocks, listed = call("session.list_blocks", { session_id = s.session_id })
      if viewed and listed then
        local sess = { session_id = s.session_id, label = s.label, windows = {}, blocks = {} }
        for wi, w in ipairs((view and view.windows) or {}) do
          table.insert(sess.windows, { window_id = w.window_id, label = w.label, index = wi })
        end
        for _, b in ipairs((blocks and blocks.blocks) or {}) do
          if b.creator_name == "com.superlogical.terminal" then
            local st, read = block(s, b, "program_status")
            if read then
              local ti = block(s, b, "title")
              local records = (st and st.records) or {}
              -- Where an agent works names its project; only asked for terminals with agents.
              local pw = next(records) and block(s, b, "pwd") or nil
              table.insert(sess.blocks, {
                block_id = b.block_id,
                window_id = b.window_id,
                title = ti and ti.title or nil,
                records = records,
                pwd = pw and pw.pwd or nil,
              })
            end
          end
        end
        table.insert(out.sessions, sess)
      end
    end
    return out
    """#
}
