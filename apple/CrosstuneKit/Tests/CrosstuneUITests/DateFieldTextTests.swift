import Testing

@testable import CrosstuneUI

/// The date fields and loop mode say the same words as the web.
@Suite struct DateFieldTextTests {
    @Test func dateWordsMatchWeb() throws {
        try expectMatchesWeb(
            "web/src/ui/partialDate.ts",
            [
                ("YEAR_LABEL", RecordingEditorText.year),
                ("MONTH_LABEL", RecordingEditorText.month), ("DAY_LABEL", RecordingEditorText.day),
                ("CLEAR_DATE", DateFieldText.clearDate), ("TODAY", DateFieldText.today),
                ("THIS_MONTH", DateFieldText.thisMonth), ("THIS_YEAR", DateFieldText.thisYear),
            ])
    }

    @Test(
        arguments: [
            (true, ["Today", "Clear Date"]),
            (false, ["Today"]),
        ] as [(Bool, [String])])
    func theFooterOffersClearDateOnlyWhenAskedTo(offersClear: Bool, titles: [String]) {
        #expect(DateFieldFooter.buttonTitles(pickTitle: DateFieldText.today, offersClear: offersClear) == titles)
    }

    @Test func gridArrowWordsMatchWeb() throws {
        try expectMatchesWeb(
            "web/src/ui/partialDate.ts",
            [
                ("PREVIOUS_YEAR", MonthGrid.previousYear), ("NEXT_YEAR", MonthGrid.nextYear),
                ("PREVIOUS_YEARS", YearGrid.previousYears), ("NEXT_YEARS", YearGrid.nextYears),
            ])
    }

    @Test func loopWordsMatchWeb() throws {
        try expectMatchesWeb(
            "web/src/features/practice/practiceCopy.ts",
            [("NO_LOOP", PracticeText.noLoop), ("NO_LOOPS_YET", PracticeText.noLoopsYet)])
    }
}
