import Testing
@testable import RexLightsCore

/// Screens captured from Codex 0.179.
@Suite("Codex questions while working")
struct QueuedQuestionTests {
    private let queued = """
    • Working (6s • esc to interrupt)

    • Queued follow-up inputs
      ? 2 questions
        ⇧← to answer
                                                 ⚠ weekly limit: 24% left · /status
    ────────────────────────────────────────────────────────────────────────────────
    › my draft text
    ────────────────────────────────────────────────────────────────────────────────
      GPT-6.3-Astra high · /tmp/x
    """
    private let first = """
    • Queued follow-up inputs


      1 of 2
      What’s your favourite colour?

      › 1. Blue
        2. Green
        3. Red
        4. Other

      enter submit   ⌃] skip   ⇧→ main prompt   ⇧← next question
    """

    private func lines(_ text: String) -> [String] { text.components(separatedBy: "\n") }

    @Test func countsQuestionsAboveTheInputBox() {
        #expect(QueuedQuestions.count(in: lines(queued)) == 2)
        #expect(ChoicePrompt.detect(in: lines(queued)) == nil)
        #expect(QueuedQuestions.count(in: lines(queued.replacingOccurrences(of: "2 questions", with: "1 question"))) == 1)
    }

    @Test func ignoresOldListsAndOtherKeys() {
        let old = queued.replacingOccurrences(of: "    ⇧← to answer", with: "    ⇧← to answer\n a\n b\n c\n d")
        #expect(QueuedQuestions.count(in: lines(old)) == nil)
        #expect(QueuedQuestions.count(in: lines(queued.replacingOccurrences(of: "⇧←", with: "⌥↑"))) == nil)
        #expect(QueuedQuestions.count(in: lines(first)) == nil)
        #expect(QueuedQuestions.count(in: []) == nil)
    }

    @Test func openedQuestionsAreAPrompt() {
        let prompt = ChoicePrompt.detect(in: lines(first))
        #expect(prompt?.question == "What’s your favourite colour?")
        #expect(prompt?.options.map(\.label) == ["Blue", "Green", "Red", "Other"])
        #expect(prompt?.selected == 0)
        #expect(prompt?.step == "1/2")
        let last = ChoicePrompt.detect(in: lines(first.replacingOccurrences(of: "  1 of 2\n", with: "")))
        #expect(last != nil)
        #expect(last?.step == nil)
    }
}
