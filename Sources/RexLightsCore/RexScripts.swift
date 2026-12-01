/// Lua scripts run with `rex do -`.
public enum RexScripts {
    /// Collects every session, window and terminal's program status records in
    /// one process. Run with `rex do - --json`; parse with
    /// `RexParser.parseSnapshot`.
    ///
    /// A script can only call methods in sessions it is attached to, so it
    /// attaches to each one first.
    public static let snapshot = #"""
    local out = { sessions = {} }
    local list = rex.call("session.list") or {}
    for _, s in ipairs(list.sessions or {}) do
      local sess = { session_id = s.session_id, label = s.label, windows = {}, blocks = {} }
      rex.call("session.attach", { session_id = s.session_id })
      local view = rex.call("session.view", { session_id = s.session_id })
      for wi, w in ipairs((view and view.windows) or {}) do
        table.insert(sess.windows, { window_id = w.window_id, label = w.label, index = wi })
      end
      local blocks = rex.call("session.list_blocks", { session_id = s.session_id })
      for _, b in ipairs((blocks and blocks.blocks) or {}) do
        if b.creator_name == "com.superlogical.terminal" then
          local st = rex.call("block.method", { session_id = s.session_id, block_id = b.block_id, method = "program_status" })
          local ti = rex.call("block.method", { session_id = s.session_id, block_id = b.block_id, method = "title" })
          table.insert(sess.blocks, {
            block_id = b.block_id,
            window_id = b.window_id,
            title = ti and ti.title or nil,
            records = (st and st.records) or {},
          })
        end
      end
      table.insert(out.sessions, sess)
    end
    return out
    """#
}
