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
}
