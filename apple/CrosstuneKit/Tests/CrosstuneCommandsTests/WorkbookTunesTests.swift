import CrosstuneCommands
import Foundation
import Testing

/// A file that a musician could bring, and the tunes it gives.
private struct TuneWorkbook: CustomTestStringConvertible, Sendable {
    let testDescription: String
    let file: @Sendable () throws -> Data
    var played: Set<String> = []
    let tunes: [FoundTune]
}

private let tuneWorkbooks = [
    TuneWorkbook(
        testDescription: "a title above the column names",
        file: {
            workbookFile(cells: [
                ["Our Tune List 2024"], [],
                ["#", "Tune", "Key", "Type"],
                [.number(1), "Fox in the Barley", "G", "Reel"],
                [.number(2), "Widow Pratt's Waltz", "Em", "Waltz"],
            ])
        },
        tunes: [
            FoundTune(title: "Fox in the Barley", key: "G", tuneType: "Reel"),
            FoundTune(title: "Widow Pratt's Waltz", key: "E", modes: ["minor"], tuneType: "Waltz"),
        ]),
    TuneWorkbook(
        testDescription: "statuses, dates, and links",
        file: {
            workbookFile(cells: [
                ["Name", "Progress", "Date Learned", "Video", "Learned From"],
                ["Fox in the Barley", "Known", .number(43586), "https://example.com/fox?a=1&b=2", "Ann, Tom"],
                ["Millrace Hornpipe", "Working on", "13/5/2019", "", ""],
                ["Copper Kettle Reel", "someday", "5/6/2019", "https://example.com/kettle", "Rachel"],
            ])
        },
        tunes: [
            FoundTune(
                title: "Fox in the Barley", status: "known", learnedFromNames: ["Ann", "Tom"], learnedOn: "2019-05-01",
                links: [FoundLink(url: "https://example.com/fox?a=1&b=2")]),
            FoundTune(title: "Millrace Hornpipe", status: "learning", learnedOn: "2019-05-13"),
            FoundTune(
                title: "Copper Kettle Reel", learnedFromNames: ["Rachel"], learnedOn: "2019-06-05",
                links: [FoundLink(url: "https://example.com/kettle")], notImported: ["Status someday"]),
        ]),
    TuneWorkbook(
        testDescription: "two tuning columns",
        file: {
            workbookFile(cells: [
                ["Tune", "Fiddle Tuning", "Banjo Tuning"],
                ["Fox in the Barley", "AEAE", "Sawmill"],
                ["Millrace Hornpipe", "Standard", ""],
            ])
        },
        played: ["violin", "five_string_banjo"],
        tunes: [
            FoundTune(
                title: "Fox in the Barley",
                tunings: ["violin": "Cross A (AEAE)", "five_string_banjo": "Sawmill (gDGCD)"]),
            FoundTune(title: "Millrace Hornpipe", tunings: ["violin": "Standard (GDAE)"]),
        ]),
    TuneWorkbook(
        testDescription: "dates that count from 1904",
        file: { try importFile("workbooks/learned-on-date-1904.xlsx") },
        tunes: [
            FoundTune(title: "Lost Girl", learnedOn: "2023-05-02"),
            FoundTune(title: "Lost John", notImported: ["Learned On 2019"]),
        ]),
]

struct WorkbookTunesTests {
    @Test(arguments: tuneWorkbooks)
    fileprivate func readsTheTunesOfAWorkbook(_ workbook: TuneWorkbook) throws {
        let read = try Workbook.read(workbook.file())
        let table = try ImportTable(rows: try #require(read.tabs.first).rows)
        let choices = try table.chooseColumns(played: workbook.played)
        #expect(try table.tunes(with: choices, date1904: read.date1904) == workbook.tunes)
    }
}
