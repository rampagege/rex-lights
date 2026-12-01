import Foundation

/// Made-up agents for README screenshots and recordings (`RexLights --demo`),
/// so no real session shows up in them. A 16-second loop over three sessions:
/// one agent asks for approval, one finishes, one fails, the rest keep busy.
///
///     0–4 s   working          → the pet works
///     4–10 s  one needs you    → the pet hops, the caption shows only that one
///     10–13 s working again, the checkout refactor finishes (green)
///     13–16 s the docs build fails (red), the pet shakes
public enum DemoScript {
    public static let period: TimeInterval = 16

    public static func agents(at elapsed: TimeInterval, start: Date) -> [Agent] {
        let t = max(0, elapsed).truncatingRemainder(dividingBy: period)
        let loopStart = start.addingTimeInterval(max(0, elapsed) - t)
        func at(_ second: TimeInterval) -> Date { loopStart.addingTimeInterval(second) }

        func agent(
            _ session: (id: String, label: String), _ block: String, _ state: AgentState, app: String,
            title: String, msg: String? = nil, kind: BlockedKind? = nil, progress: Int? = nil, since: Date
        ) -> Agent {
            Agent(
                sessionID: session.id, sessionLabel: session.label, windowID: "\(session.id)-w1", windowIndex: 1,
                blockID: block, recordID: "", state: state, app: app, title: title, msg: msg, kind: kind,
                progress: progress, updatedAt: since
            )
        }

        let web = (id: "demo-web", label: "storefront")
        let api = (id: "demo-api", label: "billing-api")
        let docs = (id: "demo-docs", label: "docs")

        let checkoutDone = t >= 11
        let asking = (4..<10).contains(t)
        let docsFailed = t >= 13

        return [
            checkoutDone
                ? agent(web, "b1", .done, app: "claude", title: L("Refactor checkout flow", "重构结账流程"),
                        msg: L("Done: 14 tests pass", "完成：14 个测试通过"), since: at(11))
                : agent(web, "b1", .working, app: "claude", title: L("Refactor checkout flow", "重构结账流程"),
                        msg: L("Splitting CartView into smaller views", "把 CartView 拆成小组件"),
                        progress: 20 + Int(t / 11 * 75), since: at(0)),
            agent(web, "b2", .working, app: "codex", title: L("Write API tests", "补 API 测试"),
                  msg: L("Running pytest -k orders", "正在跑 pytest -k orders"), since: at(1)),
            asking
                ? agent(web, "b3", .blocked, app: "claude", title: L("Fix login redirect", "修复登录跳转"),
                        msg: L("Allow edit to src/auth.ts?", "允许修改 src/auth.ts 吗？"), kind: .permission, since: at(4))
                : agent(web, "b3", .working, app: "claude", title: L("Fix login redirect", "修复登录跳转"),
                        msg: L("Reading src/auth.ts", "正在读 src/auth.ts"), since: at(t < 4 ? 0 : 10)),
            agent(api, "b4", .done, app: "claude", title: L("Upgrade to Postgres 17", "升级到 Postgres 17"),
                  msg: L("Migration ready for review", "迁移脚本可以 review 了"), since: loopStart.addingTimeInterval(-90)),
            agent(api, "b5", .idle, app: "codex", title: L("Waiting for input", "等待输入"), since: loopStart.addingTimeInterval(-600)),
            docsFailed
                ? agent(docs, "b6", .error, app: "claude", title: L("Update the install guide", "更新安装说明"),
                        msg: L("Build failed: broken link in README", "构建失败：README 里有死链"), since: at(13))
                : agent(docs, "b6", .working, app: "claude", title: L("Update the install guide", "更新安装说明"),
                        msg: L("Writing the Gatekeeper section", "正在写 Gatekeeper 那一节"), since: at(2)),
            agent(docs, "b7", .idle, app: "claude", title: L("Waiting for input", "等待输入"), since: loopStart.addingTimeInterval(-900)),
        ]
    }
}
