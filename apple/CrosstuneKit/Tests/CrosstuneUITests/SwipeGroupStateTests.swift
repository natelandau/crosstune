import Testing

@testable import CrosstuneDesign

@MainActor
struct SwipeGroupStateTests {
    @Test func openingOneClosesTheOther() {
        let group = SwipeGroupState()
        group.opened("a", edge: .trailing)
        group.opened("b", edge: .leading)
        #expect(group.edge(of: "a") == nil)
        #expect(group.edge(of: "b") == .leading)
    }

    /// A row that disappears, loses its actions, or starts selecting leaves no stale open row.
    @Test func rowLeavingClosesIt() {
        let group = SwipeGroupState()
        group.opened("a", edge: .trailing)
        group.rowLeft("b")
        #expect(group.edge(of: "a") == .trailing)
        group.rowLeft("a")
        #expect(group.edge(of: "a") == nil)
    }

    /// Any row's tap, the open row's own included, only closes the open row.
    @Test func tapWhileARowIsOpenOnlyCloses() {
        let group = SwipeGroupState()
        group.opened("a", edge: .trailing)
        #expect(group.tapOnRow())
        #expect(group.edge(of: "a") == nil)
    }

    @Test func tapWithNothingOpenPassesThrough() {
        #expect(SwipeGroupState().tapOnRow() == false)
    }
}
