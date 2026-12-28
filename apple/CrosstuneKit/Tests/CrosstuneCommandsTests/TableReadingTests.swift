import CrosstuneCommands
import Testing

struct TableReadingTests {
    /// A row gives a tune when it has any value to import, so a count that is kept apart from the
    /// reader must follow the same rule.
    @Test func readsUpToTheLimitAndCountsTheRest() throws {
        let table = try ImportTable(rows: [
            ["Title", "Key", "Stars"], ["Sally Ann", "A", "5"], ["", "D", ""], ["1.", "", ""], ["", "", "4"],
            ["Lost Girl", "", ""], ["Cluck Old Hen", "A", ""],
        ])
        var choices = try table.chooseColumns(played: [])
        let reading = try table.read(with: choices, limit: 2)
        #expect(reading.tunes.map(\.tune.title) == ["Sally Ann", ""])
        #expect(reading.tunes.map(\.row) == [1, 2])
        #expect(reading.tuneCount == 4)

        choices.setTarget(.dontImport, forColumn: 0)
        let withoutTitles = try table.read(with: choices, limit: 2)
        #expect(withoutTitles.tunes.isEmpty)
        #expect(withoutTitles.tuneCount == 6)
        #expect(withoutTitles.firstRows == [1, 2])
    }

    @Test func showsTheNameAndFirstValuesOfEachColumn() throws {
        let long = String(repeating: "a", count: 81)
        let table = try ImportTable(rows: [
            ["Title", "", "Page", "Tuning"], ["Sally Ann", "", "https://example.com/a", "Violin: AEAE"],
            ["Lost Girl", long, "", ""], ["Cluck Old Hen", "", "", "Banjo: capo 2"], ["Red Haired Boy", "", "", ""],
        ])
        let columns = try table.read(with: table.chooseColumns(played: [])).columns
        #expect(columns.map(\.name) == ["Title", "", "Page", "Tuning"])
        #expect(
            columns.map(\.samples) == [
                ["Sally Ann", "Lost Girl", "Cluck Old Hen"], [String(repeating: "a", count: 80) + "…"],
                ["https://example.com/a"], ["Violin: AEAE", "Banjo: capo 2"],
            ])
        #expect(columns.map(\.nameTheirInstruments) == [false, false, false, true])
    }

    nonisolated static let tuningColumns: [(values: [String], all: [String])] = [
        (["GDAE"], ["violin", "mandolin"]),
        (["GDAE", "my own"], []),
    ]

    /// The page says that several instruments use all of a column's tunings only when each has all.
    @Test(arguments: tuningColumns)
    func namesTheInstrumentsWithEveryTuning(values: [String], all: [String]) throws {
        let table = try ImportTable(
            rows: [["Title", "Tuning"]] + values.enumerated().map { ["Tune \($0.offset)", $0.element] })
        let choices = try table.chooseColumns(played: ["violin", "mandolin"])
        #expect(choices.targets[1] == .chooseInstrument)
        let column = try table.read(with: choices).columns[1]
        #expect(Set(all).isSubset(of: choices.fittingInstruments[1] ?? []))
        #expect(Set(all).isSubset(of: column.instrumentsWithEveryTuning))
        #expect(column.instrumentsWithEveryTuning.isEmpty == all.isEmpty)
    }

    /// Tunings that name no instrument would all be lost under it.
    @Test func offersTuningsOnlyForAColumnThatNamesItsInstruments() throws {
        let table = try ImportTable(rows: [
            ["Title", "Tuning", "Extra"], ["Sally Ann", "Violin: AEAE", "GDAE"], ["Lost Girl", "", "GDAE"],
        ])
        var choices = try table.chooseColumns(played: ["violin", "mandolin"])
        #expect(choices.targets == [.title, .tunings, .chooseInstrument])
        choices.setTarget(.notes, forColumn: 1)
        let columns = try table.read(with: choices).columns
        let offers = columns.indices.map { choices.offers(forColumn: $0, summary: columns[$0]) }
        #expect(offers.map { $0.others.contains(.tunings) } == [false, true, false])
        #expect(offers.map(\.suggested.isEmpty) == [true, true, false])
        #expect(offers[2].suggested.contains(.tuning(instrument: "mandolin")))
        #expect(offers[2].tunings.contains(.tuning(instrument: "mandolin")) == false)
    }

    @Test(arguments: [(rows: [["-", ""], ["?"]], isBlank: true), (rows: [["-", "1"]], isBlank: false)])
    func aTableWithNoLetterOrNumberIsBlank(rows: [[String]], isBlank: Bool) throws {
        #expect(try ImportTable(rows: rows).isBlank == isBlank)
    }
}
