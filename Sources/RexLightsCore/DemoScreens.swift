import Foundation

/// What each of `DemoScript`'s agents has on screen, for the hover preview and
/// the overview in README recordings. Made up, in the style of Claude Code and
/// Codex; the one waiting for approval ends in a real numbered prompt, so the
/// answer buttons show.
public extension DemoScript {
    /// The foreground process every demo screen reports: the agent itself.
    static let demoPID = 4242

    static func screen(for agent: Agent) -> TerminalScreen {
        let lines = history(for: agent) + demoLines(for: agent)
        return TerminalScreen(lines: lines, columns: 96, rows: lines.count, foregroundPID: demoPID, owners: [agent.recordID: demoPID])
    }

    /// Earlier work, so a screen fills a preview the way a real one does.
    private static func history(for agent: Agent) -> [TermLine] {
        let dim = TermStyle(foreground: .palette(8))
        let green = TermStyle(foreground: .palette(2))
        let bold = TermStyle(bold: true)
        func tool(_ name: String, _ argument: String, _ result: String) -> [TermLine] {
            [TermLine([TermRun("⏺ ", green), TermRun(name, bold), TermRun("(\(argument))")]),
             TermLine([TermRun("  ⎿  ", dim), TermRun(result, dim)]), TermLine()]
        }
        func codex(_ verb: String, _ what: String, _ detail: String) -> [TermLine] {
            [TermLine([TermRun("• ", dim), TermRun(verb, bold), TermRun(" " + what)]),
             TermLine([TermRun("  └ ", dim), TermRun(detail, dim)]), TermLine()]
        }
        switch agent.blockID {
        case "b1":
            return tool("Search", "pattern: \"CartView\"", "Found 9 files")
                + tool("Read", "src/checkout/CartSummary.tsx", "Read 64 lines")
                + tool("Read", "src/checkout/cart.test.tsx", "Read 230 lines")
                + tool("Bash", "git switch -c refactor/cart-view", "Switched to a new branch 'refactor/cart-view'")
        case "b2":
            return codex("Explored", "the orders API", "Search refund in app/") + codex("Ran", "pytest -q", "41 passed in 3.2s")
                + codex("Read", "app/api/orders.py", "214 lines")
        case "b3":
            return tool("Search", "pattern: \"redirect\\(\"", "Found 6 files")
                + tool("Read", "src/routes/login.tsx", "Read 120 lines")
                + tool("Bash", "npm test -- auth", "PASS  src/auth.test.ts (9 tests)")
                + tool("Read", "src/lib/safeNext.ts", "Read 22 lines")
        case "b4":
            return tool("Read", "docker-compose.yml", "Read 48 lines")
                + tool("Update", "docker-compose.yml", "Updated docker-compose.yml with 1 addition and 1 removal")
                + tool("Bash", "docker compose up -d db", "Container billing-db-1  Started")
                + tool("Search", "pattern: \"pg_stat_statements\"", "Found 2 files")
        case "b6":
            return tool("Read", "docs/install.md", "Read 61 lines")
                + tool("Search", "pattern: \"Gatekeeper\"", "Found 3 files")
                + tool("Bash", "npm run docs:lint", "✓ 18 files checked")
        default:
            return []
        }
    }

    private static func demoLines(for agent: Agent) -> [TermLine] {
        let plain = TermStyle()
        let dim = TermStyle(foreground: .palette(8))
        let bold = TermStyle(bold: true)
        let claude = TermStyle(foreground: .rgb(215, 119, 87))
        let green = TermStyle(foreground: .palette(2))
        let red = TermStyle(foreground: .palette(1))
        let removed = TermStyle(foreground: .rgb(255, 220, 220), background: .rgb(110, 30, 35))
        let added = TermStyle(foreground: .rgb(220, 255, 220), background: .rgb(25, 85, 40))
        let blue = TermStyle(foreground: .palette(4))

        func line(_ runs: (String, TermStyle)...) -> TermLine { TermLine(runs.map { TermRun($0.0, $0.1) }) }
        func tool(_ name: String, _ argument: String) -> TermLine {
            line(("⏺ ", green), (name, bold), ("(\(argument))", plain))
        }
        func result(_ text: String, _ style: TermStyle = dim) -> TermLine { line(("  ⎿  ", dim), (text, style)) }
        func say(_ text: String) -> TermLine { line(("⏺ ", plain), (text, plain)) }
        let rule = line((String(repeating: "─", count: 96), dim))
        let claudeInput = [rule, line(("> ", plain)), rule, line(("  ⏵⏵ accept edits on ", claude), ("(shift+tab to cycle)", dim))]
        let blank = TermLine()

        switch agent.blockID {
        case "b1": // Refactor checkout flow
            return [
                tool("Read", "src/checkout/CartView.tsx"), result("Read 412 lines"), blank,
                say(L("CartView does four jobs; I'll split it into CartItems, CartSummary and PromoCode.",
                      "CartView 一个组件干了四件事，拆成 CartItems、CartSummary 和 PromoCode。")), blank,
                tool("Write", "src/checkout/CartItems.tsx"), result("Wrote 96 lines to src/checkout/CartItems.tsx"), blank,
                tool("Update", "src/checkout/CartView.tsx"), result("Updated src/checkout/CartView.tsx with 31 additions and 188 removals"), blank,
                tool("Bash", "npm test -- checkout"), result("PASS  src/checkout/cart.test.tsx (14 tests)", green), blank,
                agent.state == .done
                    ? say(L("Done. CartView is down to 120 lines and all 14 checkout tests pass.",
                            "完成。CartView 只剩 120 行，结账相关的 14 个测试全部通过。"))
                    : line(("✻ ", claude), ("Splitting CartView… ", claude), ("(2m 14s · ↓ 3.1k tokens · esc to interrupt)", dim)),
                blank,
            ] + claudeInput

        case "b2": // Write API tests (Codex)
            return [
                line(("• ", dim), ("Explored", bold)), line(("  └ ", dim), ("Read orders.py, refunds.py, test_orders.py", dim)), blank,
                line(("• ", dim), ("Added ", bold), ("tests/test_orders_api.py ", plain), ("(+118 -0)", green)), blank,
                line(("• ", dim), ("Ran ", bold), ("pytest -k orders", plain)),
                line(("  └ ", dim), ("collected 23 items", dim)),
                line(("    ", plain), ("tests/test_orders_api.py ", plain), ("............", green), ("F", red), ("..........", green)),
                line(("    ", plain), ("FAILED ", red), ("test_partial_refund - assert 200 == 422", plain)), blank,
                line(("• ", dim), (L("The failing test caught a real bug: partial refunds skip validation. Fixing refunds.py.",
                                     "这个失败的测试抓到了真 bug：部分退款没做校验。正在改 refunds.py。"), plain)), blank,
                line(("◦ ", blue), ("Working ", bold), ("(1m 02s • esc to interrupt)", dim)), blank,
                line(("› ", plain), ("Ask Codex to do anything", dim)),
            ]

        case "b3": // Fix login redirect
            let start = [
                tool("Read", "src/auth.ts"), result("Read 88 lines"), blank,
                say(L("After login it always goes to \"/\" and drops ?next=. I'll pass a safe next through.",
                      "登录后总是跳到「/」，丢了 ?next=。改成带上校验过的 next。")), blank,
            ]
            guard agent.state == .blocked else {
                return start + [line(("✻ ", claude), ("Reading src/auth.ts… ", claude), ("(34s · esc to interrupt)", dim)), blank] + claudeInput
            }
            return start + [
                tool("Update", "src/auth.ts"),
                rule,
                line((" Edit file", bold)),
                line((" src/auth.ts", dim)),
                line(("   41 ", dim), ("-    return redirect(\"/\")                          ", removed)),
                line(("   41 ", dim), ("+    return redirect(safeNext(params.next) ?? \"/\")  ", added)),
                blank,
                line((" Do you want to make this edit to auth.ts?", plain)),
                line((" ❯ 1. Yes", claude)),
                line(("   2. Yes, allow all edits during this session (shift+tab)", plain)),
                line(("   3. No, and tell Claude what to do differently (esc)", plain)),
            ]

        case "b4": // Upgrade to Postgres 17, done
            return [
                tool("Bash", "npm run migrate:check"), result("✓ 14 migrations apply cleanly on Postgres 17", green), blank,
                say(L("The upgrade is ready for review:", "升级可以 review 了：")),
                line(("  • ", dim), (L("Docker image and CI service moved to postgres:17", "Docker 镜像和 CI 服务换成 postgres:17"), plain)),
                line(("  • ", dim), (L("Two reports used columns Postgres 17 removed; updated", "两个报表用了 Postgres 17 删掉的列，已改"), plain)),
                line(("  • ", dim), (L("New migration 0042_pg17.sql: index rebuilds only, no data changes",
                                       "新迁移 0042_pg17.sql：只重建索引，不动数据"), plain)),
                blank,
            ] + claudeInput

        case "b6": // Update the install guide
            if agent.state == .error {
                return [
                    tool("Update", "docs/install.md"), result("Updated docs/install.md with 24 additions"), blank,
                    tool("Bash", "npm run docs:build"),
                    result("Error: broken link in README.md: ./docs/instal.md", red),
                    result("did you mean ./docs/install.md?", red), blank,
                    say(L("The docs build failed on one broken link.", "文档构建失败：有一个死链。")), blank,
                ] + claudeInput
            }
            return [
                tool("Read", "README.md"), result("Read 152 lines"), blank,
                tool("Update", "docs/install.md"), result("Updated docs/install.md with 24 additions"), blank,
                line(("✻ ", claude), ("Writing the Gatekeeper section… ", claude), ("(48s · esc to interrupt)", dim)), blank,
            ] + claudeInput

        default: // idle
            return agent.app == "codex"
                ? [line((">_ ", dim), ("OpenAI Codex", bold)), blank, line(("› ", plain), ("Ask Codex to do anything", dim))]
                : [line(("✻ ", claude), ("Welcome to Claude Code!", bold)), blank] + claudeInput
        }
    }
}
