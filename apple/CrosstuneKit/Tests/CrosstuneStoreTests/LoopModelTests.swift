import CrosstuneStore
import Foundation
import Testing

private let bounds = LoopSpan(startMs: 1000, endMs: 61000)
private func span(_ start: Int64, _ end: Int64) -> LoopSpan { LoopSpan(startMs: start, endMs: end) }
private func placed(_ id: String, _ start: Int64, _ end: Int64, _ color: Int = 0) -> PlacedLoop {
    PlacedLoop(id: id, span: span(start, end), color: color)
}

struct LoopModelTests {
    struct ClampCase: Sendable {
        let input: LoopSpan
        let expected: LoopSpan?
    }

    @Test(arguments: [
        ClampCase(input: span(0, 5000), expected: span(1000, 5000)),
        ClampCase(input: span(60800, 70000), expected: nil),
        ClampCase(input: span(60000, 70000), expected: span(60000, 61000)),
    ])
    func clamp(_ c: ClampCase) {
        #expect(LoopModel.clamp(c.input, to: bounds) == c.expected)
    }

    @Test(arguments: [
        (LoopModel.Edge.end, Int64(2100), span(2000, 2500)),
        (LoopModel.Edge.end, Int64(70_000), span(2000, 61_000)),
        (LoopModel.Edge.start, Int64(0), span(1000, 4000)),
        (LoopModel.Edge.start, Int64(4800), span(3500, 4000)),
    ])
    func resize(_ edge: LoopModel.Edge, _ to: Int64, _ expected: LoopSpan) {
        #expect(LoopModel.resize(span(2000, 4000), edge: edge, to: to, bounds: bounds) == expected)
    }

    @Test(arguments: [(Int64(10_040), Int64(10_000)), (Int64(10_100), Int64(10_100))])
    func snap(_ ms: Int64, _ expected: Int64) {
        #expect(LoopModel.snap(ms, to: [10_000], msPerPoint: 10) == expected)
    }

    @Test func colorOrderHoldsEverySlotOnce() {
        #expect(LoopModel.colorOrder.sorted() == Array(0..<LoopModel.colorCount))
    }

    struct PickColorCase: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let loops: [PlacedLoop]
        let expected: Int
    }

    private static let order = LoopModel.colorOrder

    /// A loop of each color, away from the span the picks are for.
    private static func far(_ colors: some Sequence<Int>) -> [PlacedLoop] {
        colors.enumerated().map { index, color in
            placed("far\(index)", Int64(100 * (index + 1)), Int64(100 * (index + 1) + 50), color)
        }
    }

    /// A loop of each color, over the span the picks are for.
    private static func overlapping(_ colors: some Sequence<Int>) -> [PlacedLoop] {
        colors.enumerated().map { index, color in placed("over\(index)", 4, 6, color) }
    }

    @Test(arguments: [
        PickColorCase(testDescription: "a first loop takes the first color", loops: [], expected: order[0]),
        PickColorCase(
            testDescription: "a used color is not picked while others are free", loops: far([order[0]]),
            expected: order[1]),
        PickColorCase(
            testDescription: "the only unused color is picked", loops: far(order.dropLast()), expected: order[5]),
        PickColorCase(
            testDescription: "the overlapping, previous, and next loops' colors are avoided",
            loops: overlapping([order[0]]) + [placed("before", 0, 3, order[1]), placed("after", 9, 12, order[2])]
                + far(order[3...]),
            expected: order[3]),
        PickColorCase(
            testDescription: "a tie goes to the first color in the order", loops: overlapping(order + [order[3]]),
            expected: order[0]),
        PickColorCase(
            testDescription: "a tie among neighbors goes to the color least used overall",
            loops: overlapping(order) + far([order[0], order[0], order[1]]), expected: order[2]),
    ])
    func pickColor(_ c: PickColorCase) {
        #expect(LoopModel.pickColor(for: span(5, 8), among: c.loops) == c.expected)
    }

    struct PartCase: Sendable {
        let structure: String?
        let used: [String]
        let expected: [String]
    }

    @Test(arguments: [
        PartCase(structure: "AABB", used: [], expected: ["A part", "B part"]),
        PartCase(structure: "aabbcc", used: ["B part"], expected: ["A part", "C part", "B part"]),
        PartCase(structure: "AB(x3)", used: [], expected: ["A part", "B part"]),
        PartCase(structure: "AABB (CC)", used: [], expected: ["A part", "B part"]),
        PartCase(structure: "aabb", used: [], expected: ["A part", "B part"]),
        PartCase(structure: "AABBCC", used: [], expected: ["A part", "B part", "C part"]),
        PartCase(structure: "ABAC", used: [], expected: ["A part", "B part", "C part"]),
        PartCase(structure: "A A B B", used: [], expected: ["A part", "B part"]),
        // ß uppercases to SS, which is no part letter.
        PartCase(structure: "AßB", used: [], expected: ["A part", "B part"]),
        PartCase(structure: "", used: [], expected: []),
        PartCase(structure: nil, used: [], expected: []),
    ])
    func partSuggestions(_ c: PartCase) {
        #expect(LoopModel.partSuggestions(partStructure: c.structure, used: c.used) == c.expected)
    }

    private static let a = placed("a", 10_000, 20_000)
    private static let b = placed("b", 30_000, 40_000)
    private static let ab = [a, b]

    struct LoopAtCase: Sendable {
        let ms: Int64
        let loops: [PlacedLoop]
        let expected: String?
    }

    @Test(arguments: [
        LoopAtCase(ms: 15_000, loops: ab, expected: "a"),
        LoopAtCase(ms: 10_000, loops: ab, expected: "a"),
        LoopAtCase(ms: 20_000, loops: ab, expected: nil),
        LoopAtCase(ms: 20_000, loops: [a, placed("c", 20_000, 25_000), b], expected: "c"),
        LoopAtCase(ms: 25_000, loops: ab, expected: nil),
    ])
    func loopAt(_ c: LoopAtCase) {
        #expect(LoopModel.loop(at: c.ms, in: c.loops)?.id == c.expected)
    }

    @Test(arguments: [(Self.a, span(1000, 30_000)), (Self.b, span(20_000, 61_000))])
    func roomAround(_ loop: PlacedLoop, _ expected: LoopSpan) {
        #expect(LoopModel.room(around: loop.span, in: Self.ab, bounds: bounds) == expected)
    }

    @Test(arguments: [
        (Int64(25_000), span(20_000, 30_000) as LoopSpan?), (Int64(5000), span(1000, 10_000)),
        (Int64(15_000), nil),
    ])
    func freeGap(_ ms: Int64, _ expected: LoopSpan?) {
        #expect(LoopModel.freeGap(at: ms, in: Self.ab, bounds: bounds) == expected)
    }

    struct NewLoopCase: Sendable {
        let ms: Int64
        let loops: [PlacedLoop]
        let expected: LoopModel.NewLoop
    }

    @Test(arguments: [
        NewLoopCase(ms: 25_000, loops: ab, expected: .span(span(21_000, 29_000))),
        NewLoopCase(ms: 21_000, loops: ab, expected: .span(span(20_000, 25_000))),
        NewLoopCase(ms: 3000, loops: ab, expected: .span(span(1000, 7000))),
        NewLoopCase(ms: 15_000, loops: ab, expected: .inside(id: "a")),
        NewLoopCase(ms: 20_250, loops: [a, placed("c", 20_500, 30_000)], expected: .span(span(20_000, 20_500))),
        NewLoopCase(ms: 20_250, loops: [a, placed("c", 20_499, 30_000)], expected: .noRoom),
    ])
    func newLoop(_ c: NewLoopCase) {
        #expect(LoopModel.newLoop(at: c.ms, in: c.loops, bounds: bounds) == c.expected)
    }

    @Test func newLoopAtTheCapWinsOverEverythingElse() {
        let full = (0..<LoopModel.maxLoops).map { placed("l\($0)", Int64($0) * 100, Int64($0) * 100 + 50) }
        #expect(LoopModel.newLoop(at: 15_000, in: full, bounds: bounds) == .atCap)
        #expect(LoopModel.newLoop(at: 50, in: full, bounds: bounds) == .atCap)
    }

    struct StepCase: Sendable {
        let direction: LoopModel.Direction
        var loops = LoopModelTests.ab
        let selected: String?
        let expected: String?
    }

    /// The switcher walks the loops in timeline order with No loop between the last and the
    /// first; a selection no longer among the loops counts as No loop.
    @Test(arguments: [
        StepCase(direction: .next, selected: nil, expected: "a"),
        StepCase(direction: .next, selected: "a", expected: "b"),
        StepCase(direction: .next, selected: "b", expected: nil),
        StepCase(direction: .previous, selected: nil, expected: "b"),
        StepCase(direction: .previous, selected: "b", expected: "a"),
        StepCase(direction: .previous, selected: "a", expected: nil),
        StepCase(direction: .next, selected: "gone", expected: "a"),
        StepCase(direction: .next, loops: [], selected: nil, expected: nil),
    ])
    func steppedLoop(_ c: StepCase) {
        #expect(LoopModel.steppedLoop(c.direction, in: c.loops, selectedID: c.selected) == c.expected)
    }
}
