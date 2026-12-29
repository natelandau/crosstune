import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import GRDB
import Synchronization
import Testing

@testable import CrosstuneCommands
@testable import CrosstuneUI

/// How a pasted table, a file, and its tabs and columns lead to the review.
@MainActor
struct ImportSourcesTests {
    private static let tuningTable = "Title\tTuning\nSally Ann\tGDAE\nCluck Old Hen\t"
    static let keyTable = "Title\tKey\tExtra\nSally Ann\tA\tFrom Bob\nCluck Old Hen\tD\tFrom Ann"

    let root = TemporaryRoot()
    let store: CrosstuneStore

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
    func opened(isWide: Bool, analytics: AnalyticsClient = .noop) async throws -> ImportModel {
        try await seed()
        let model = ImportModel(
            store: store, analytics: analytics, entry: .settings, isOffline: { false },
            importService: { FakeImportService(isAllowanceKnown: false) })
        await model.setShowsColumnsOnReview(isWide)
        return model
    }

    /// A model after Continue on the pasted `text`.
    func pasted(
        _ text: String, isWide: Bool, analytics: AnalyticsClient = .noop
    ) async throws -> ImportModel {
        let model = try await opened(isWide: isWide, analytics: analytics)
        model.choose(.paste)
        model.text = text
        await model.pressContinue()
        return model
    }

    /// Opens a file of `fixtures/import/workbooks`.
    func open(_ workbook: String, in model: ImportModel) async throws {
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
        await model.pressContinue()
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
        #expect((model.review?.untidyText != nil) == needsAI)
    }

    // MARK: Links

    private nonisolated static let trackLink = "https://tracks.example/a"

    /// A model that shows its lookup of ``trackLink``, which waits until the test yields to
    /// `answer`.
    private func lookingUp(
        isOffline: Bool = false
    ) async throws -> (model: ImportModel, answer: AsyncStream<Void>.Continuation) {
        try await seed()
        let model = ImportModel(
            store: store, analytics: .noop, entry: .settings, isOffline: { isOffline }, importService: { nil })
        let (answers, answer) = AsyncStream.makeStream(of: Void.self)
        model.lookUpLink = { url in
            for await _ in answers { break }
            try Task.checkCancellation()
            return ResolvedLink(
                provider: "other", url: url, title: "Sally Ann - Ann", trackTitle: "Sally Ann", performer: "Ann")
        }
        model.choose(.paste)
        model.text = Self.trackLink
        await model.pressContinue()
        return (model, answer)
    }

    @Test func aPastedLinkIsNamedBeforeTheReview() async throws {
        let (model, answer) = try await lookingUp()
        #expect(model.page == .reading)
        #expect(model.linkProgress == LinkLookupProgress(done: 0, total: 1))
        answer.yield()
        try await eventually { model.page == .review }
        #expect(model.review?.rows.map(\.tune.title) == ["Sally Ann"])
        #expect(model.review?.rows.map(\.tune.performer) == ["Ann"])
        #expect(model.review?.rows.first?.tune.links == [FoundLink(url: Self.trackLink, title: "Sally Ann - Ann")])

        // Back passes the lookup, and Continue does not look the links up again.
        let review = model.review
        model.back()
        #expect(model.page == .paste)
        await model.pressContinue()
        #expect(model.page == .review)
        #expect(model.review === review)
    }

    private final class RunningLookups: Sendable {
        let count = Mutex(0)
    }

    @Test func leavingTheLookupStopsIt() async throws {
        let lookups = RunningLookups()
        let model = try await opened(isWide: false)
        model.lookUpLink = { url in
            lookups.count.withLock { $0 += 1 }
            defer { lookups.count.withLock { $0 -= 1 } }
            // Ends only when it is cancelled.
            try await Task.sleep(for: .seconds(3600))
            return unresolvedLink(url)
        }
        model.choose(.paste)
        model.text = Self.trackLink
        // Continue starts again after Back.
        for _ in 1...2 {
            await model.pressContinue()
            try await eventually { lookups.count.withLock { $0 } == 1 }
            #expect(model.page == .reading)
            model.back()
            #expect(model.isReading == false)
            try await eventually { lookups.count.withLock { $0 } == 0 }
            #expect(model.page == .paste)
        }

        // The page of a file has no Continue to a lookup that has stopped.
        model.readFile = { _ in Data(Self.trackLink.utf8) }
        model.openFiles([root.url.appending(path: "links.txt")])
        try await eventually { model.page == .reading }
        model.back()
        #expect(model.page == .file)
        #expect(model.showsContinue == false)
    }

    @Test func aLinkWithNoNameWaitsForATitle() async throws {
        let (model, _) = try await lookingUp(isOffline: true)
        #expect(model.page == .review)
        #expect(model.review?.rows.map(\.tune.title) == [""])
        #expect(model.hasTunesToAdd == false)
    }

    private final class Connection {
        var isOffline = true
    }

    /// The last link has a service that does not work, so it can be asked again each time.
    @Test func continueLooksUpOnlyTheLinksThatGotNoAnswer() async throws {
        try await seed()
        let connection = Connection()
        let model = ImportModel(
            store: store, analytics: .noop, entry: .settings, isOffline: { connection.isOffline },
            importService: { nil })
        let (named, unnamed, down) =
            ("https://tracks.example/a", "https://tracks.example/b", "https://down.example/c")
        let (second, listed) = ("https://tracks.example/d", "https://tracks.example/e")
        let names = [named: "Sally Ann", second: "Another Name", listed: "Old Joe Clark"]
        let asked = Mutex<[String]>([])
        model.lookUpLink = { url in
            asked.withLock { $0.append(url) }
            if url == down { throw URLError(.timedOut) }
            return ResolvedLink(provider: "other", url: url, title: names[url])
        }
        func titles() -> [String]? { model.review?.rows.map(\.tune.title) }
        func returnToReview() async throws {
            model.back()
            #expect(model.page == .paste)
            await model.pressContinue()
            try await eventually { model.page == .review }
        }

        model.choose(.paste)
        model.text = Self.trackLink
        let found = [("", [named, second]), ("", [unnamed]), ("", [down]), ("Old Joe", [listed])]
            .map { title, urls in FoundTune(title: title, links: urls.map { FoundLink(url: $0) }) }
        model.readList = { _ in ListRead(tunes: found, lineCount: found.count) }
        await model.pressContinue()
        let review = try #require(model.review)
        #expect(titles() == ["", "", "", "Old Joe"])
        #expect(review.isEdited == false)
        try await returnToReview()
        #expect(asked.withLock { $0 }.isEmpty)

        review.setIncluded(false, row: "row-1")
        review.change(row: "row-0") { $0.key = "A" }
        // No link names a tune again whose title the person took away.
        review.setTitle("", row: "row-3")
        connection.isOffline = false
        try await returnToReview()
        #expect(model.review === review)
        #expect(titles() == ["Sally Ann", "", "", ""])
        #expect(review.rows.map(\.included) == [true, false, true, true])
        #expect(review.rows.first?.tune.key == "A")
        #expect(asked.withLock { $0 }.sorted() == [down, named, unnamed, second])

        review.setTitle("", row: "row-0")
        try await returnToReview()
        #expect(titles() == ["", "", "", ""])
        #expect(asked.withLock { $0 }.sorted() == [down, down, named, unnamed, second])
    }

    @Test(arguments: [
        "https://music.apple.com/us/playlist/jam/pl.abc123", " https://open.spotify.com/playlist/37i9dQZF1DX\n",
    ])
    func aPastedPlaylistOpensThePageOfPlaylists(text: String) async throws {
        let model = try await pasted(text, isWide: false)
        #expect(model.page == .link)
        #expect(model.playlist == text.trimmingCharacters(in: .whitespacesAndNewlines))
        model.back()
        model.text = ""
        #expect(model.hasSomethingToLose)
    }

    // MARK: Columns

    @Test("Continue waits for the tuning column's instrument", arguments: [false, true])
    func continueWaitsForTheTuningColumnsInstrument(isWide: Bool) async throws {
        let model = try await pasted(Self.tuningTable, isWide: isWide)
        #expect(model.page == (isWide ? .review : .columns))
        #expect(model.leftToChoose == 1)
        #expect(model.isReadyToContinue == false)
        #expect(model.hasTunesToAdd == false)
        await model.pressContinue()
        #expect(model.page == (isWide ? .review : .columns))

        await model.setTarget(.tuning(instrument: "mandolin"), forColumn: 1)?.value
        #expect(model.leftToChoose == 0)
        if !isWide { await model.pressContinue() }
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

    @Test(arguments: [false, true])
    func aListLostBeforeAColumnChangeIsStillSaid(isWide: Bool) async throws {
        let model = try await pasted(Self.keyTable, isWide: isWide)
        if !isWide { await model.pressContinue() }
        let list = try await store.write { writer in try writer.createList("Chosen", at: noon) }
        let earlier = try #require(model.review)
        earlier.refresh(try await ReviewSession.Opening.read(from: store))
        earlier.listKey = .existing(list)
        try await store.write { writer in try writer.deleteList(list, at: noon) }
        earlier.refresh(try await ReviewSession.Opening.read(from: store))
        if !isWide { model.back() }
        await model.setTarget(.dontImport, forColumn: 1)?.value
        if !isWide { await model.pressContinue() }
        #expect(model.page == .review)
        #expect(model.review !== earlier)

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
        await wide.pressContinue()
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

        // The next import starts at the sources, also with tabs that were not imported.
        model.readyMainButton(after: model.mainButtonWait)
        model.importAnotherList()
        #expect(model.page == .source)
        #expect(model.workbook == nil)
        #expect(model.hasSomethingToLose == false)
    }

    /// Each row that is not one of the tunes: a title above the names, the names, their repeat, a row
    /// with nothing to import, and an empty row.
    @Test func aTabSaysTheNumberThatItsColumnsPageOpensWith() throws {
        let tables: [(rows: [[String]], count: Int)] = [
            (
                [
                    ["Spring"], ["Title", "Key", "Other"], ["Sally Ann", "A", ""], ["Title", "Key", "Other"],
                    ["", "", "x"], [], ["Lost Girl", "D", "x"],
                ], 2
            ),
            ([["Sally Ann", "A"], ["Lost Girl", "D"], ["Snowdrop", "C"]], 3),
        ]
        let workbook = try FoundWorkbook(
            Workbook(tabs: tables.map { Workbook.Tab(name: "Tab", rows: $0.rows) }, date1904: false), name: "Jam",
            played: [])
        #expect(workbook.tabs.map(\.rowCount) == tables.map(\.count))
        for tab in workbook.tabs {
            #expect(try ReadTable(tab.found, played: []).tuneCount == tab.rowCount)
        }
    }

    @Test func aWorkbookWithOneTabAsksNothing() async throws {
        let model = try await opened(isWide: false)
        try await open("shared-strings.xlsx", in: model)
        #expect(model.page == .columns)
        // Back leads to the page of the file, which can go forward again.
        model.back()
        #expect(model.page == .file)
        #expect(model.isReadyToContinue)
        await model.pressContinue()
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

    /// Files whose names say that they hold text. A failure is nil for one that opens.
    nonisolated static let filesNamedAsText: [(name: String, bytes: Data, failure: String?)] = {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data("tune\nkey".utf8)
        let utf16 = "Title,Key\nSally Ann,A".data(using: .utf16)
        return [
            ("tunes.txt", png, ImportCopy.fileNotReadable),
            ("tunes.csv", Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data("tune,key".utf8), ImportCopy.fileNotReadable),
            ("tunes.tsv", Data("%PDF-1.7\ntune\tkey".utf8), ImportCopy.fileNotReadable),
            ("tunes.txt", Data("PK\u{3}\u{4}tune".utf8), ImportCopy.fileNotReadable),
            ("tunes.csv", Data("tune,\0key".utf8), ImportCopy.fileNotReadable),
            ("tunes.csv", utf16 ?? Data(), nil),
            ("tunes.txt", utf16 ?? Data(), nil),
        ]
    }()

    @Test(arguments: filesNamedAsText)
    func aFileNamedAsTextIsReadOnlyWhenItHoldsText(name: String, bytes: Data, failure: String?) async throws {
        let model = try await opened(isWide: true)
        model.readFile = { _ in bytes }
        model.openFiles([root.url.appending(path: name)])
        try await eventually { !model.isReading }
        #expect(model.failure == failure)
        #expect(model.page == (failure == nil ? .review : .file))
    }

    @Test(arguments: ["tunes.csv", "tunes.txt"])
    func anExcelFileOpensUnderAnotherName(name: String) async throws {
        let model = try await opened(isWide: true)
        let workbook = SharedCases.root.appending(path: "import/workbooks/inline-strings.xlsx")
        model.readFile = { _ in try Data(contentsOf: workbook) }
        model.openFiles([root.url.appending(path: name)])
        try await eventually { !model.isReading }
        #expect(model.review?.rows.map(\.tune.title) == ["Lost Girl"])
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

    /// A narrow window makes the review again after Back and another choice.
    @Test func aReviewWithOtherColumnsIsNotReportedAgain() async throws {
        let sink = RecordingAnalyticsSink()
        let model = try await pasted("Title\tNotes\nSally Ann\tFrom Bob", isWide: false, analytics: sink.client)
        #expect(model.page == .columns)
        await model.pressContinue()
        let first = try #require(model.review?.id)
        model.back()
        await model.setTarget(.dontImport, forColumn: 1)?.value
        await model.pressContinue()
        #expect(model.review?.id != first)
        #expect(sink.captures.count { $0.name == "import_reviewed" } == 1)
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
