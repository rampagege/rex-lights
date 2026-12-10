import Testing
@testable import RexLightsCore

@Suite("Overview filter")
struct OverviewFilterTests {
    @Test func offersEverythingThenStatesThatHaveAgents() {
        let choices = OverviewFilter.choices(counts: [.working: 3, .resting: 2, .needsYou: 1, .failed: 0], active: nil)
        #expect(choices == [nil, .needsYou, .working, .resting])
    }

    @Test func keepsTheActiveFilterWhenItEmpties() {
        let choices = OverviewFilter.choices(counts: [.working: 3], active: .needsYou)
        #expect(choices == [nil, .needsYou, .working])
    }

    @Test func tabGoesRoundBothWays() {
        let choices: [Signal?] = [nil, .needsYou, .working]
        #expect(OverviewFilter.step(from: nil, in: choices) == .needsYou)
        #expect(OverviewFilter.step(from: .working, in: choices) == nil)
        #expect(OverviewFilter.step(from: nil, in: choices, backwards: true) == .working)
        #expect(OverviewFilter.step(from: .finished, in: choices) == .needsYou)   // gone: as if on everything
    }

    @Test func signalStorageKeysRoundTrip() {
        for signal in Signal.allCases {
            #expect(Signal(storageKey: signal.storageKey) == signal)
        }
        #expect(Signal(storageKey: "") == nil)
        #expect(Signal(storageKey: "unknown") == nil)
    }
}
