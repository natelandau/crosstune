import CrosstuneCommands
import Testing

struct ReviewModelTests {
    @Test func everyFoundTuneIsACheckedRowOfItsOwn() {
        let tunes = [FoundTune(title: "Lost Girl", key: "A"), FoundTune(title: "Lost Girl"), FoundTune(title: "")]
        let review = buildRows(tunes)
        #expect(review.rows.map(\.tune) == tunes)
        #expect(review.rows.map(\.included) == [true, true, true])
        #expect(Set(review.rows.map(\.key)).count == tunes.count)
        #expect(review.dropped == 0)
    }

    @Test(arguments: [(500, 0), (501, 1), (620, 120)])
    func tunesPastTheLimitAreCounted(found: Int, dropped: Int) {
        let review = buildRows((0..<found).map { FoundTune(title: "Tune \($0)") })
        #expect(review.rows.count == 500)
        #expect(review.rows.last?.tune.title == "Tune 499")
        #expect(review.dropped == dropped)
    }

    /// The limit counts code points, so a cut can come between a letter and its accent.
    @Test(arguments: [
        (String(repeating: "a", count: 200), String(repeating: "a", count: 200), false),
        (String(repeating: "a", count: 201), String(repeating: "a", count: 200), true),
        (
            String(repeating: "a", count: 199) + "e\u{301}", String(repeating: "a", count: 199) + "e", true
        ),
    ])
    func aLongTitleIsCutAndMarked(written: String, title: String, shortened: Bool) throws {
        let row = try #require(buildRows([FoundTune(title: written)]).rows.first)
        #expect(Array(row.tune.title.unicodeScalars) == Array(title.unicodeScalars))
        #expect(row.shortened == shortened)
    }
}
