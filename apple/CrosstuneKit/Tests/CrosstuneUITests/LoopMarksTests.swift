import CrosstuneDesign
import Foundation
import Testing

/// The cases the web player passes too, so both clients lay out loop marks the same way.
private let casesURL = URL(filePath: #filePath)
    .deletingLastPathComponent()  // CrosstuneUITests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // CrosstuneKit
    .deletingLastPathComponent()  // apple
    .deletingLastPathComponent()  // repository root
    .appending(path: "fixtures/player/loop-marks.json")

struct LoopMarksCase: Decodable, CustomTestStringConvertible {
    struct Loop: Decodable {
        var id: String
        var startMs: Int
        var endMs: Int
    }

    struct Expected: Decodable {
        var id: String
        var markLeftPx: Double
        var markWidthPx: Double
        var targetLeftPx: Double
        var targetWidthPx: Double
    }

    var lengthMs: Int
    var widthPx: Double
    var minTargetPx: Double
    var loops: [Loop]
    var expect: [Expected]

    var testDescription: String { "\(loops.count) loops \(loops.map(\.id).joined(separator: ","))" }
}

private let cases: [LoopMarksCase] = {
    let data = try! Data(contentsOf: casesURL)
    return try! JSONDecoder().decode([LoopMarksCase].self, from: data)
}()

@Suite struct LoopMarksTests {
    @Test func casesAreNotEmpty() {
        #expect(!cases.isEmpty)
    }

    @Test(arguments: cases)
    func layoutMatchesSharedCase(_ shared: LoopMarksCase) {
        let marks = LoopMarks.layout(
            lengthMs: shared.lengthMs, widthPoints: shared.widthPx, minTargetPoints: shared.minTargetPx,
            loops: shared.loops.map { LoopMarks.Loop(id: $0.id, startMs: $0.startMs, endMs: $0.endMs) })
        #expect(marks.count == shared.expect.count)
        for (mark, expected) in zip(marks, shared.expect) {
            #expect(mark.id == expected.id)
            #expect(abs(mark.markLeft - expected.markLeftPx) < 0.001)
            #expect(abs(mark.markWidth - expected.markWidthPx) < 0.001)
            #expect(abs(mark.targetLeft - expected.targetLeftPx) < 0.001)
            #expect(abs(mark.targetWidth - expected.targetWidthPx) < 0.001)
        }
    }

    @Test(arguments: cases)
    func marksAndTargetsNeverOverlap(_ shared: LoopMarksCase) {
        let marks = LoopMarks.layout(
            lengthMs: shared.lengthMs, widthPoints: shared.widthPx, minTargetPoints: shared.minTargetPx,
            loops: shared.loops.map { LoopMarks.Loop(id: $0.id, startMs: $0.startMs, endMs: $0.endMs) })
        var markRight = 0.0
        var targetRight = 0.0
        for mark in marks {
            #expect(mark.markLeft >= markRight)
            #expect(mark.targetLeft >= targetRight)
            #expect(mark.markWidth >= 0)
            markRight = mark.markLeft + mark.markWidth
            targetRight = mark.targetLeft + mark.targetWidth
        }
    }
}
