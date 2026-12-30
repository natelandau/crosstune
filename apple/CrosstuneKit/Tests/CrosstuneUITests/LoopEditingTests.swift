import Foundation
import Testing

@testable import CrosstuneUI

@MainActor
struct LoopEditingTests {
    /// The line says the same words as the web's loops tip, for a finger and for a pointer.
    @Test(arguments: [(LoopsTip.touchLine, "touch"), (LoopsTip.pointerLine, "mouse")])
    func theTipLineMatchesTheWeb(line: String, input: String) throws {
        let web = try #require(try webTipLine("loops", input: input), "tipCopy.ts has no \(input) loops line")
        let newLoop = try #require(try webCopy("web/src/features/practice/practiceCopy.ts")["NEW_LOOP"])
        #expect(line == web.replacing("${NEW_LOOP}", with: newLoop))
    }
}
