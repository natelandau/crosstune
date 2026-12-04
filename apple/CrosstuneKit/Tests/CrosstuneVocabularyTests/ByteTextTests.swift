import CrosstuneVocabulary
import Testing

struct ByteTextTests {
    @Test(arguments: [
        (999, "999\u{00A0}B"), (1_499, "1\u{00A0}KB"), (999_000, "999\u{00A0}KB"), (1_000_000, "1\u{00A0}MB"),
        (1_999_999, "1.9\u{00A0}MB"),
        (12_340_000, "12.3\u{00A0}MB"), (999_999_999, "999.9\u{00A0}MB"), (2_000_000_000, "2\u{00A0}GB"),
        (5_380_000_000, "5.3\u{00A0}GB"),
    ])
    func truncatesLargeSizesRatherThanRounding(bytes: Int64, text: String) {
        #expect(ByteText.bytes(bytes) == text)
    }
}
