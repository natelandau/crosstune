import CrosstuneDesign
import Foundation
import Testing

/// The cases the web player passes too, so both clients word each tool the same way.
private let casesURL = URL(filePath: #filePath)
    .deletingLastPathComponent()  // CrosstuneUITests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // CrosstuneKit
    .deletingLastPathComponent()  // apple
    .deletingLastPathComponent()  // repository root
    .appending(path: "fixtures/player/tool-captions.json")

struct ToolCaptionCase: Decodable, CustomTestStringConvertible {
    struct Expected: Decodable {
        var caption: String
        var state: String
    }

    var tool: String
    var speedPercent: Int
    var pitchCents: Int
    var isolate: String
    var repeatingLoopName: String?
    var expect: Expected

    /// The color the cases' repeating loop takes, which the shared cases leave out.
    static let loopColor = 3

    var testDescription: String {
        "\(tool) \(speedPercent)% \(pitchCents) \(isolate) \(repeatingLoopName ?? "-")"
    }

    /// The caption of the case's tool, or nil for a tool or isolate setting the app has none of.
    var result: ToolCaptionResult? {
        switch tool {
        case "speed": ToolCaption.speed(percent: speedPercent)
        case "pitch": ToolCaption.pitch(cents: pitchCents)
        case "isolate": ToolCaption.Isolate(rawValue: isolate).map(ToolCaption.isolate)
        case "loops": ToolCaption.loops(repeating: repeatingLoopName.map { ($0, Self.loopColor) })
        default: nil
        }
    }
}

extension ToolCaptionCase {
    /// The state the case names, with a loop in the cases' loop color.
    var expectedState: ToolCaptionResult.State? {
        switch expect.state {
        case "default": .default
        case "changed": .changed
        case "loop": .loop(color: Self.loopColor)
        default: nil
        }
    }
}

private let cases: [ToolCaptionCase] = {
    let data = try! Data(contentsOf: casesURL)
    return try! JSONDecoder().decode([ToolCaptionCase].self, from: data)
}()

@Suite struct ToolCaptionTests {
    @Test func casesAreNotEmpty() {
        #expect(!cases.isEmpty)
    }

    @Test(arguments: cases)
    func captionMatchesSharedCase(_ shared: ToolCaptionCase) throws {
        let result = try #require(shared.result)
        #expect(result.caption == shared.expect.caption)
        #expect(result.state == shared.expectedState)
    }
}
