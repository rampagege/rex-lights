import Foundation
import Testing
@testable import RexLightsCore

@Suite("Demo script")
struct DemoScriptTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private let policy = SignalPolicy()

    private func overall(at second: TimeInterval) -> Signal? {
        let now = start.addingTimeInterval(second)
        return DemoScript.agents(at: second, start: start)
            .map { policy.signal(for: $0, now: now, acknowledgedAt: nil) }
            .min()
    }

    @Test func walksThroughEveryMoodTheReadmeShows() {
        #expect(overall(at: 1) == .working)
        #expect(overall(at: 6) == .needsYou)
        #expect(overall(at: 11.5) == .working)
        #expect(overall(at: 14) == .failed)
    }

    @Test func loopsWithFreshTimestamps() {
        let first = DemoScript.agents(at: 1, start: start)
        let later = DemoScript.agents(at: 1 + DemoScript.period * 3, start: start)
        #expect(first.map(\.state) == later.map(\.state))
        #expect(later.map(\.id) == first.map(\.id))
        // The finished agent stays fresh (green) in every loop.
        let now = start.addingTimeInterval(1 + DemoScript.period * 3)
        #expect(later.contains { policy.signal(for: $0, now: now, acknowledgedAt: nil) == .finished })
    }
}
