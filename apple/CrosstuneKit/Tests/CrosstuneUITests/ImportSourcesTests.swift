import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import GRDB
import Testing

@testable import CrosstuneCommands
@testable import CrosstuneUI

/// How a pasted table, a file, and its tabs and columns lead to the review.
@MainActor
struct ImportSourcesTests {
    private static let tuningTable = "Title\tTuning\nSally Ann\tGDAE\nCluck Old Hen\t"
    private static let keyTable = "Title\tKey\tExtra\nSally Ann\tA\tFrom Bob\nCluck Old Hen\tD\tFrom Ann"

    private let root = TemporaryRoot()
    private let store: CrosstuneStore

    init() throws {
        store = try root.open()
    }

    private func seed() async throws {
        try await store.write { writer in
            try writer.put(
                UserSettings(
                    id: settingsID(clerkUserID: store.userID), createdAt: noon, audioQuality: "standard",
                    instruments: ["violin", "mandolin"], newTuneGenre: "Bluegrass", newTuneStatus: "want_to_learn"),
                at: noon)
        }
    }

    /// A model in a window that shows the columns on the review, or on a page of their own.
    private func opened(isWide: Bool, analytics: AnalyticsClient = .noop) async throws -> ImportModel {
        try await seed()
        let model = ImportModel(
            store: store, analytics: analytics, entry: .settings, isOffline: { false }, hasImportService: { true })
        await model.setShowsColumnsOnReview(isWide)
        return model
    }

    /// A model after Continue on the pasted `text`.
    private func pasted(
        _ text: String, isWide: Bool, analytics: AnalyticsClient = .noop
    ) async throws -> ImportModel {
        let model = try await opened(isWide: isWide, analytics: analytics)
        model.choose(.paste)
        model.text = text
        await model.continueToNextPage()
        return model
    }

    /// Opens a file of `fixtures/import/workbooks`.
    private func open(_ workbook: String, in model: ImportModel) async throws {
        model.openFiles([SharedCases.root.appending(path: "import/workbooks/\(workbook)")])
        try await eventually { !model.isReading }
    }

    private func add(_ model: ImportModel) async throws {
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
    }

    private func storedTunes() async throws -> [Tune] {
        try await store.read { db in try Tune.order(Tune.CodingKeys.title).fetchAll(db) }
    }

    // MARK: Paste

    @Test("pastes a Markdown list through to the catalog")
    func pastesAMarkdownListThroughToTheCatalog() async throws {
        let model = try await pasted(
            """
            | Tune | Key |
            |---|---|
            | Sally Ann | A |
            | Cluck Old Hen | A modal |

            Red Haired Boy
            """, isWide: false)
        #expect(model.page == .columns)
        await model.continueToNextPage()
        #expect(model.page == .review)
        try await add(model)

        let stored = try await storedTunes()
        #expect(stored.map(\.title) == ["Cluck Old Hen", "Red Haired Boy", "Sally Ann"])
        #expect(stored.map(\.key) == ["A", nil, "A"])
        #expect(stored.map(\.modes) == [["modal"], [], []])
    }

    /// Only a list can be read better by another reader, and a table with nothing in it is a list.
    nonisolated static let pastes: [(text: String, page: ImportPage, needsAI: Bool)] = [
        ("Sally Ann\nCluck Old Hen", .review, false),
        (String(repeating: "Sally Ann ", count: 9), .review, true),
        ("Title\tKey\n\(String(repeating: "Sally Ann ", count: 9))\tA", .columns, false),
        ("| - | - |\n|---|---|\n| - | - |", .review, false),
    ]

    @Test(arguments: pastes)
    func aPasteIsReadAsATableFirst(text: String, page: ImportPage, needsAI: Bool) async throws {
        let model = try await pasted(text, isWide: false)
        #expect(model.page == page)
        #expect(model.listNeedsAI == needsAI)
    }

    // MARK: Columns

    @Test("Continue waits for the tuning column's instrument", arguments: [false, true])
    func continueWaitsForTheTuningColumnsInstrument(isWide: Bool) async throws {
        let model = try await pasted(Self.tuningTable, isWide: isWide)
        #expect(model.page == (isWide ? .review : .columns))
        #expect(model.leftToChoose == 1)
        #expect(model.isReadyToContinue == false)
        #expect(model.hasTunesToAdd == false)
        await model.continueToNextPage()
        #expect(model.page == (isWide ? .review : .columns))

        await model.setTarget(.tuning(instrument: "mandolin"), forColumn: 1)?.value
        #expect(model.leftToChoose == 0)
        if !isWide { await model.continueToNextPage() }
        #expect(model.page == .review)
        try await add(model)
        let tunings = try await storedTunes().map { tuningEntry($0.tunings, instrument: "mandolin").tuning }
        #expect(tunings == [nil, Vocabulary.standardTunings["mandolin"]])
    }

    /// The tune of an open row keeps its place in the new review, so a change that comes late from
    /// its fields would land on another tune.
    @Test func aLateChangeToAReviewBeforeAColumnChangeDoesNothing() async throws {
        let model = try await pasted(Self.keyTable, isWide: true)
        let earlier = try #require(model.review)
        await model.setTarget(.dontImport, forColumn: 1)?.value
        let review = try #require(model.review)
        #expect(review.id != earlier.id)
        earlier.setTitle("Late", row: "row-0")
        #expect(review.rows.map(\.tune.title) == ["Sally Ann", "Cluck Old Hen"])
        #expect(review.rows.map(\.tune.key) == [nil, nil])
        #expect(model.review === review)
    }

    /// What the person did in the review before a column changes.
    enum EarlierWork: CaseIterable {
        case none, list, status, title

        /// Whether a new review would lose it.
        var isOnRows: Bool { self == .status || self == .title }
    }

    @Test(arguments: EarlierWork.allCases)
    func aColumnChangeAsksOnlyBeforeItLosesWork(work: EarlierWork) async throws {
        let model = try await pasted(Self.keyTable, isWide: true)
        let earlier = try #require(model.review)
        switch work {
        case .none: break
        case .list:
            earlier.listKey = .new
            earlier.listName = "Fall jam"
        case .status: earlier.setStatusForAll("known")
        case .title: earlier.setTitle("Edited", row: "row-0")
        }

        // The same choice again is no change.
        await model.setTarget(.key, forColumn: 1)?.value
        #expect(model.review === earlier)
        #expect(model.confirmsDiscard == false)

        await model.setTarget(.notes, forColumn: 2)?.value
        #expect(model.confirmsDiscard == work.isOnRows)
        if work.isOnRows {
            model.confirmsDiscard = false
            #expect(model.review === earlier)
            #expect(model.columnChoices?.targets[2] != .notes)
            await model.setTarget(.notes, forColumn: 2)?.value
            model.discard()
        }
        let review = try #require(model.review)
        #expect(review !== earlier)
        #expect(review.rows.map(\.tune.notes) == ["From Bob", "From Ann"])
        #expect(review.list == (work == .list ? .new(name: "Fall jam") : .none))
    }

    @Test func aListLostBeforeAColumnChangeIsStillSaid() async throws {
        let model = try await pasted(Self.keyTable, isWide: true)
        let list = try await store.write { writer in try writer.createList("Chosen", at: noon) }
        let earlier = try #require(model.review)
        earlier.refresh(try await ReviewSession.Opening.read(from: store))
        earlier.listKey = .existing(list)
        try await store.write { writer in try writer.deleteList(list, at: noon) }
        await model.setTarget(.dontImport, forColumn: 1)?.value

        model.readyMainButton(after: model.mainButtonWait)
        await #expect(throws: CommandError.listNotFound) { try await model.add() }
        #expect(model.failure == ImportCopy.listGone)
    }

    @Test func theFirstRowGoesInAndOutOfTheTunes() async throws {
        let model = try await pasted(Self.keyTable, isWide: true)
        let targets = model.columnChoices?.targets
        await model.setFirstRowIsColumnNames(false)?.value
        #expect(model.review?.rows.map(\.tune.title) == ["Title", "Sally Ann", "Cluck Old Hen"])
        #expect(model.columnChoices?.targets == targets)
        await model.setFirstRowIsColumnNames(true)?.value
        #expect(model.review?.rows.map(\.tune.title) == ["Sally Ann", "Cluck Old Hen"])
        #expect(model.columnChoices?.targets == targets)
    }

    @Test func aTableWithNoTitlesWaitsForThem() async throws {
        let model = try await pasted("| Title | Key |\n|---|---|\n| Sally Ann | A |\n\nRed Haired Boy", isWide: true)
        #expect(model.review?.rows.count == 2)
        await model.setTarget(.dontImport, forColumn: 0)?.value
        #expect(model.review?.rows.isEmpty == true)
        #expect(model.leftToChoose == 1)
        #expect(model.hasTunesToAdd == false)
        await model.setTarget(.title, forColumn: 0)?.value
        #expect(model.review?.rows.count == 2)
        #expect(model.leftToChoose == 0)
    }

    /// The most that one import adds is read for the review, and the rest is counted.
    @Test func tunesPastTheMostThatOneImportAddsAreCounted() async throws {
        let rows = (1...503).map { "Tune \($0)\tA" }.joined(separator: "\n")
        let model = try await pasted("Title\tKey\n\(rows)", isWide: true)
        #expect(model.review?.rows.count == 500)
        #expect(model.review?.dropped == 3)
    }

    // MARK: Window size

    @Test func aWindowThatChangesSizeKeepsTheWork() async throws {
        let model = try await pasted(Self.keyTable, isWide: true)
        let review = try #require(model.review)
        review.setTitle("Edited", row: "row-0")
        await model.setShowsColumnsOnReview(false)
        #expect(model.page == .review)
        #expect(model.review === review)

        model.back()
        #expect(model.page == .columns)
        await model.setShowsColumnsOnReview(true)
        #expect(model.page == .review)
        #expect(model.review === review)
        #expect(review.rows.first?.tune.title == "Edited")
    }

    @Test func aNarrowWindowGoesBackToAColumnThatWaits() async throws {
        let model = try await pasted(Self.tuningTable, isWide: true)
        #expect(model.page == .review)
        await model.setShowsColumnsOnReview(false)
        #expect(model.page == .columns)
        await model.setTarget(.dontImport, forColumn: 1)?.value
        await model.setShowsColumnsOnReview(true)
        #expect(model.page == .review)
        #expect(model.leftToChoose == 0)
    }

    @Test func backFromTheReviewPassesTheColumnsThatItShows() async throws {
        let wide = try await pasted(Self.keyTable, isWide: true)
        wide.back()
        #expect(wide.page == .paste)
        await wide.continueToNextPage()
        #expect(wide.page == .review)
    }

    // MARK: Files

    @Test("a workbook with two tabs asks which one")
    func aWorkbookWithTwoTabsAsksWhichOne() async throws {
        let model = try await opened(isWide: true)
        try await open("two-tabs.xlsx", in: model)
        #expect(model.page == .tab)
        let tabs = try #require(model.workbook?.tabs)
        #expect(tabs.map(\.name) == ["Tunes", "Want to Learn", "Blank"])
        #expect(tabs.map(\.isBlank) == [false, false, true])
        await model.chooseTab(tabs[2])
        #expect(model.page == .tab)

        await model.chooseTab(tabs[1])
        #expect(model.review?.rows.map(\.tune.title) == ["Forked Deer"])
        try await add(model)

        // The other tabs can come next, and nothing is lost without them.
        model.readyMainButton(after: model.mainButtonWait)
        model.importAnotherList()
        #expect(model.page == .tab)
        #expect(model.hasSomethingToLose == false)
        await model.chooseTab(tabs[0])
        #expect(model.review?.rows.map(\.tune.title) == ["Cluck Old Hen"])
        try await add(model)
        #expect(try await storedTunes().map(\.title) == ["Cluck Old Hen", "Forked Deer"])
    }

    @Test func aWorkbookWithOneTabAsksNothing() async throws {
        let model = try await opened(isWide: false)
        try await open("shared-strings.xlsx", in: model)
        #expect(model.page == .columns)
        // Back leads to the page of the file, which can go forward again.
        model.back()
        #expect(model.page == .file)
        #expect(model.canContinue)
        await model.continueToNextPage()
        #expect(model.page == .columns)
    }

    @Test func aDroppedFileLeavesATypedListOnItsPage() async throws {
        let model = try await opened(isWide: true)
        model.choose(.paste)
        model.text = "Typed"
        model.readFile = { _ in Data("Red Haired Boy\nSoldier's Joy".utf8) }
        model.openFiles([root.url.appending(path: "tunes.txt")])
        #expect(model.confirmsDiscard == false)
        try await eventually { model.page == .review }
        #expect(model.review?.rows.count == 2)
        try await add(model)
        #expect(model.text == "Typed")
        #expect(model.hasSomethingToLose)
    }

    nonisolated static let refusedFiles: [(file: String, failure: String)] = [
        ("password-protected.xlsx", ImportCopy.fileLocked),
        ("broken-xml.xlsx", ImportCopy.fileNotReadable),
        ("too-large-in-total.xlsx", ImportCopy.workbookTooLarge),
    ]

    @Test(arguments: refusedFiles)
    func aFileThatCannotBeImportedSaysWhy(file: String, failure: String) async throws {
        let model = try await opened(isWide: true)
        try await open(file, in: model)
        #expect(model.page == .file)
        #expect(model.failure == failure)
        #expect(model.canOpenFiles)
    }

    @Test(arguments: [("tunes.txt", "\n \n"), ("tunes.csv", "-,-\n,-")])
    func aFileWithNoTunesSaysSo(name: String, content: String) async throws {
        let model = try await opened(isWide: true)
        model.readFile = { _ in Data(content.utf8) }
        model.openFiles([root.url.appending(path: name)])
        try await eventually { !model.isReading }
        #expect(model.failure == ImportCopy.noTunesInFile)
    }

    // MARK: Reports and rows

    @Test func theReviewIsReportedOnceWithNoColumnLeftToChoose() async throws {
        let sink = RecordingAnalyticsSink()
        let model = try await pasted(Self.tuningTable, isWide: true, analytics: sink.client)
        func reports() -> Int { sink.captures.count { $0.name == "import_reviewed" } }
        #expect(model.page == .review)
        #expect(reports() == 0)
        await model.setTarget(.tuning(instrument: "violin"), forColumn: 1)?.value
        #expect(reports() == 1)
        await model.setTarget(.dontImport, forColumn: 1)?.value
        #expect(reports() == 1)
    }

    @Test func aTuneCanGetAKeyAndAStatusThatItsTableDoesNotHave() async throws {
        let model = try await pasted("Title\tNotes\nSally Ann\tFrom Bob\nLost Girl\tFrom Ann", isWide: true)
        #expect(model.columnChoices?.targets == [.title, .notes])
        let review = try #require(model.review)
        let row = try #require(review.rows.first)
        #expect(
            FoundTuneText.details(
                row.tune, status: "want_to_learn", played: ["violin"], besides: Set(model.columnChoices?.targets ?? []))
                == StatusStyle.label("want_to_learn"))
        review.change(row: row.key) { tune in
            tune.key = "A"
            tune.status = "known"
        }
        try await add(model)
        let userTunes = try await store.read { db in try UserTune.fetchAll(db) }
        let tune = try #require(try await storedTunes().last)
        #expect(tune.key == "A")
        #expect(userTunes.first { $0.tuneID == tune.id }?.status == "known")
    }

    /// The columns that a row shows, and what its details then still say.
    nonisolated static let shownColumns: [(columns: Set<ColumnTarget>, details: String)] = [
        ([.title], "A modal · Known · AEAE · from Bob · Ann"),
        ([.title, .key], "Known · AEAE · from Bob · Ann"),
        ([.title, .status, .learnedFromNames], "A modal · AEAE · Ann"),
        ([.title, .tuning(instrument: "violin")], "A modal · Known · from Bob · Ann"),
        ([.title, .tunings], "A modal · Known · from Bob · Ann"),
    ]

    @Test(arguments: shownColumns)
    func theDetailsLeaveOutWhatTheColumnsShow(columns: Set<ColumnTarget>, details: String) {
        let tune = FoundTune(
            title: "Sally Ann", key: "A", modes: ["modal"], tunings: ["violin": "AEAE"], learnedFromNames: ["Bob"],
            performer: "Ann")
        #expect(FoundTuneText.details(tune, status: "known", played: ["violin"], besides: columns) == details)
    }
}
