import SwiftUI
import Testing

@testable import CrosstuneDesign

struct ToolButtonTests {
    @Test(
        arguments: [
            ("Speed", nil),
            ("Loop 0:40", "Loop\n0:40"),
            ("Loop A ending", "Loop A\nending"),
            ("  B   part ", "B\npart"),
        ] as [(String, String?)])
    func captionBreaksOnlyBetweenWords(caption: String, lines: String?) {
        #expect(ToolCaptionLines.twoLines(caption) == lines)
    }

    /// Only an open tool that is away from its default, a repeating loop included, is ringed.
    @Test(
        arguments: [
            (ToolCaptionResult.State.default, false, false),
            (.changed, false, false),
            (.loop(color: 2), false, false),
            (.default, true, false),
            (.changed, true, true),
            (.loop(color: 2), true, true),
        ] as [(ToolCaptionResult.State, Bool, Bool)])
    @MainActor
    func ringMarksAnOpenToolAwayFromItsDefault(state: ToolCaptionResult.State, isOpen: Bool, showsRing: Bool) {
        #expect(ToolButtonFace(caption: "", state: state, isOpen: isOpen) { EmptyView() }.showsRing == showsRing)
    }
}
