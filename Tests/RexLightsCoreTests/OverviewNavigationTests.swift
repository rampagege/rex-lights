import Testing
@testable import RexLightsCore

@Suite("Overview navigation")
struct OverviewNavigationTests {
    private let columns = [["a1", "a2", "a3"], ["b1"], ["c1", "c2"]]

    @Test func startsAtTheFirstCard() {
        #expect(OverviewNavigation.move(.down, from: nil, in: columns) == "a1")
        #expect(OverviewNavigation.move(.right, from: "gone", in: columns) == "a1")
        #expect(OverviewNavigation.move(.up, from: nil, in: []) == nil)
    }

    @Test func upAndDownStayInTheColumn() {
        #expect(OverviewNavigation.move(.down, from: "a1", in: columns) == "a2")
        #expect(OverviewNavigation.move(.down, from: "a3", in: columns) == "a3")
        #expect(OverviewNavigation.move(.up, from: "a1", in: columns) == "a1")
        #expect(OverviewNavigation.move(.up, from: "c2", in: columns) == "c1")
    }

    @Test func sidewaysKeepsTheHeightWhereItCan() {
        #expect(OverviewNavigation.move(.right, from: "a3", in: columns) == "b1")
        #expect(OverviewNavigation.move(.right, from: "b1", in: columns) == "c1")
        #expect(OverviewNavigation.move(.left, from: "c2", in: columns) == "b1")
        #expect(OverviewNavigation.move(.left, from: "a2", in: columns) == "a2")
        #expect(OverviewNavigation.move(.right, from: "c1", in: columns) == "c1")
    }
}
