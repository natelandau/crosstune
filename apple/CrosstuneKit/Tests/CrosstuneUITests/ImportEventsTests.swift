import CoreGraphics
import CrosstuneAnalytics
import CrosstuneStore
import CrosstuneSync
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneCommands
@testable import CrosstuneUI

/// What an import reports: the chosen source, what read it, why a read failed, and the answers about
/// AI.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct ImportEventsTests {
    private nonisolated static let playlist = "https://music.apple.com/us/playlist/jam/pl.abc123"
    private nonisolated static let trackLink = "https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC"
    private nonisolated static let table = "Title\tKey\nSally Ann\tA\nLost Girl\tG"
    private nonisolated static let sheet = GoogleSheet(
        name: "Jam",
        workbook: Workbook(
            tabs: [Workbook.Tab(name: "Fall", rows: [["Title", "Key"], ["Sally Ann", "A"]])], date1904: false))
    /// Lines that the rules of the device read badly.
    private nonisolated static let untidyList = """
        so the tunes we did last week were Sally Ann in A and also that other one from Bob, you know it
        then Cluck Old Hen which I always forget, and we should try it in D some time soon I think
        Angeline the Baker was the last one before the break and it went well, more of that please
        after the break it was mostly waltzes, I only remember that one of them was Tombigbee Waltz
        """

    private let root = TemporaryRoot()
    private let store: CrosstuneStore
    private let sink = RecordingAnalyticsSink()

    init() throws {
        store = try root.open()
    }

    @MainActor private final class Connection {
        var isOffline = false
        /// False once the session changed to another account.
        var hasService = true
    }

    private func opened(
        _ service: FakeImportService = FakeImportService(), connection: Connection = Connection(),
        allowsPhotos: Bool = true, titles: [String] = []
    ) async throws -> ImportModel {
        try await store.write { writer in
            try writer.put(
                UserSettings(
                    id: settingsID(clerkUserID: store.userID), createdAt: noon, audioQuality: "standard",
                    instruments: ["violin"], newTuneGenre: "Bluegrass", newTuneStatus: "learning"),
                at: noon)
            for title in titles {
                let tune = Tune(id: UUID().uuidString, createdAt: noon, title: title)
                try writer.put(tune, at: noon)
                try writer.put(UserTune(createdAt: noon, tuneID: tune.id, status: "known"), at: noon)
            }
        }
        if allowsPhotos {
            try await Commands(store: store).setAIAllowed(clerkUserID: store.userID, kind: .photos, allowed: true)
        }
        let model = ImportModel(
            store: store, analytics: sink.client, entry: .settings, googleClientID: "test.apps.googleusercontent.com",
            isOffline: { connection.isOffline }, importService: { connection.hasService ? service : nil })
        model.pickSheet = { _, _ in Self.sheet }
        model.lookUpLink = { url in
            ResolvedLink(provider: "other", url: url, title: "Sally Ann", trackTitle: "Sally Ann", performer: nil)
        }
        await model.loadAllowance()
        return model
    }

    private func events(_ name: String) -> [[String: AnalyticsValue]] {
        sink.captures.filter { $0.name == name }.map(\.properties)
    }

    private var chosenSources: [AnalyticsValue?] { events("import_source_chosen").map { $0["import_source"] } }

    private var failures: [[AnalyticsValue?]] {
        events("import_read_failed").map { [$0["import_source"], $0["reason"]] }
    }

    private func paste(_ text: String, in model: ImportModel) async {
        model.choose(.paste)
        model.text = text
        await model.pressContinue()
    }

    private func openFile(_ name: String, _ content: String, in model: ImportModel) async throws {
        model.readFile = { _ in Data(content.utf8) }
        model.openFiles([root.url.appending(path: name)])
        try await eventually { !model.isReading }
    }

    private func chooseSheet(in model: ImportModel) async {
        model.readyMainButton(after: model.mainButtonWait)
        await model.chooseGoogleSheet { page, _ in page }
    }

    private func readPlaylist(in model: ImportModel) async {
        model.choose(.playlistLink)
        model.playlist = Self.playlist
        await model.pressContinue()
    }

    private func addPhotos(_ photos: [ChosenPhoto], in model: ImportModel) async throws {
        model.choose(.photos)
        try await eventually { model.page == .photos }
        model.addPhotos(photos)
        try await eventually { !model.photos.isPreparing }
    }

    private static let photo = ChosenPhoto(name: "Photo") {
        let context = CGContext(
            data: nil, width: 40, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        return try PageImage.make(from: context.makeImage()!)
    }

    private func press(_ action: () async -> Void, in model: ImportModel) async {
        model.readyMainButton(after: model.mainButtonWait)
        await action()
    }

    // MARK: The source

    @Test func eachChoiceOfASourceIsReportedOnce() async throws {
        let model = try await opened()
        for source in [ImportSource.photos, .googleSheets, .paste, .playlistLink, .file] {
            // The second choice is of the page that Back left.
            for _ in 1...2 {
                model.choose(source)
                try await eventually { model.page == source.page }
                model.back()
            }
        }
        #expect(
            chosenSources == [
                .string("photo"), .string("google_sheets"), .string("paste"), .string("playlist"), .string("file"),
            ])
    }

    @Test(arguments: [false, true])
    func aDroppedFileIsAChoiceInEveryNewImport(hasTabs: Bool) async throws {
        let model = try await opened()
        for index in 0...1 {
            if hasTabs {
                model.openFiles([SharedCases.root.appending(path: "import/workbooks/two-tabs.xlsx")])
                try await eventually { model.page == .tab }
                await model.chooseTab(try #require(model.workbook?.tabs[index]))
                if model.page == .columns { await model.pressContinue() }
            } else {
                try await openFile("tunes.txt", "Sally Ann \(UUID())", in: model)
            }
            await press({ try? await model.add() }, in: model)
        }
        #expect(chosenSources == [.string("file"), .string("file")])

        await press({ model.importAnotherList() }, in: model)
        model.choose(.file)
        #expect(chosenSources.count == 3)
    }

    /// The playlist has a page of its own, and Continue on another text comes back to the pasted one.
    @Test func aPlaylistLinkInPasteChoosesThePlaylist() async throws {
        let model = try await opened()
        await paste(Self.playlist, in: model)
        #expect(chosenSources == [.string("paste"), .string("playlist")])
        for _ in 1...2 {
            model.back()
            await model.pressContinue()
            #expect(model.page == .link)
        }
        #expect(chosenSources.count == 2)

        model.back()
        model.text = "Sally Ann"
        await model.pressContinue()
        #expect(chosenSources == [.string("paste"), .string("playlist"), .string("paste")])
        #expect(model.page == .review)
    }

    @Test(arguments: [false, true])
    func aSourceIsChosenOnlyOnceTheImportIsLetGo(discards: Bool) async throws {
        let model = try await opened()
        await paste("Sally Ann", in: model)
        model.review?.setTitle("Edited", row: try #require(model.review?.rows.first?.key))
        model.back()
        model.back()
        model.choose(.file)
        #expect(model.confirmsDiscard)
        if discards { model.discard() } else { model.confirmsDiscard = false }
        #expect(chosenSources == [.string("paste")] + (discards ? [.string("file")] : []))
    }

    // MARK: The reader

    enum Reading: CaseIterable {
        case list, links, table, textWithAI, textWithNoAnswer, textFile, linksFile, tableFile, sheet, playlist
        case pastedPlaylist, photo

        var expected: [String] {
            switch self {
            case .list: ["paste", "plain"]
            case .links: ["paste", "links"]
            case .table: ["paste", "table"]
            case .textWithAI: ["paste", "ai"]
            case .textWithNoAnswer: ["paste", "plain"]
            case .textFile: ["file", "plain"]
            case .linksFile: ["file", "links"]
            case .tableFile: ["file", "table"]
            case .sheet: ["google_sheets", "table"]
            case .playlist, .pastedPlaylist: ["playlist", "playlist"]
            case .photo: ["photo", "ai"]
            }
        }
    }

    private func read(_ reading: Reading, with service: FakeImportService, in model: ImportModel) async throws {
        switch reading {
        case .list: await paste("Sally Ann\nLost Girl", in: model)
        case .links: await paste(Self.trackLink, in: model)
        case .table: await paste(Self.table, in: model)
        case .textWithAI, .textWithNoAnswer:
            if reading == .textWithNoAnswer { service.answerText(.tunes([])) }
            await paste(Self.untidyList, in: model)
            await press({ await model.allowAI() }, in: model)
        case .textFile: try await openFile("tunes.txt", "Sally Ann\nLost Girl", in: model)
        case .linksFile: try await openFile("tunes.txt", Self.trackLink, in: model)
        case .tableFile: try await openFile("tunes.tsv", Self.table, in: model)
        case .sheet:
            model.choose(.googleSheets)
            await chooseSheet(in: model)
        case .playlist, .pastedPlaylist:
            service.answerPlaylist([
                .success(PlaylistPart(name: nil, tunes: [FoundTune(title: "Sally Ann")], nextPosition: nil))
            ])
            if reading == .playlist {
                await readPlaylist(in: model)
            } else {
                await paste(Self.playlist, in: model)
                await model.pressContinue()
            }
        case .photo:
            try await addPhotos([Self.photo], in: model)
            await model.pressContinue()
        }
        if model.page == .columns { await model.pressContinue() }
        try await eventually { model.page == .review }
    }

    @Test(arguments: Reading.allCases)
    func theReviewAndTheImportSayWhatReadTheTunes(reading: Reading) async throws {
        let service = FakeImportService()
        let model = try await opened(service)
        try await read(reading, with: service, in: model)
        await press({ try? await model.add() }, in: model)

        let expected = reading.expected.map { AnalyticsValue?.some(.string($0)) }
        for name in ["import_reviewed", "import_completed"] {
            #expect(events(name).map { [$0["import_source"], $0["reader"]] } == [expected], "\(name)")
        }
    }

    @Test func theImportSaysHowManyTunesItMerged() async throws {
        let model = try await opened(titles: ["Sally Ann"])
        await paste("Sally Ann\nLost Girl", in: model)
        let review = try #require(model.review)
        let match = try #require(review.questions.first)
        let candidate = try #require(match.candidates.first)
        review.answer(.merge(with: candidate.id), row: match.row)
        await press({ try? await model.add() }, in: model)
        let completed = try #require(events("import_completed").first)
        #expect(completed["merged_bucket"] == .string(Bucket.count(1)))
        #expect(completed["count_bucket"] == .string(Bucket.count(1)))
        #expect(completed["skipped_bucket"] == .string(Bucket.count(0)))
    }

    /// A changed column makes the review again in place, while it shows.
    @Test func aReviewThatIsMadeAgainInPlaceIsReportedOnce() async throws {
        let model = try await opened()
        await model.setShowsColumnsOnReview(true)
        await paste(Self.table, in: model)
        #expect(model.page == .review)
        model.review?.setTitle("Edited", row: try #require(model.review?.rows.first?.key))
        await model.setTarget(.dontImport, forColumn: 1)?.value
        #expect(model.confirmsDiscard)
        model.discard()
        #expect(model.review?.isEdited == false)
        await press({ try? await model.add() }, in: model)
        #expect(events("import_reviewed").count == 1)
        #expect(events("import_completed").count == 1)
    }

    enum WayBackToPhotos: CaseIterable { case offline, afterAnotherSource, withNewAnswer }

    /// The same answers are the same review to the person, whatever they did in between.
    @Test(arguments: WayBackToPhotos.allCases)
    func theSamePhotoAnswersAreReviewedOnce(way: WayBackToPhotos) async throws {
        let (service, connection) = (FakeImportService(), Connection())
        service.answer(page: 2, .failure(.refused))
        let model = try await opened(service, connection: connection)
        try await addPhotos([Self.photo, Self.photo], in: model)
        await model.pressContinue()
        try await eventually { !model.photos.isReading }
        await model.pressContinue()
        #expect(model.page == .review)
        model.back()
        model.back()
        #expect(model.page == .photos)

        switch way {
        case .offline:
            connection.isOffline = true
            await model.pressContinue()
            model.back()
            model.back()
            await model.pressContinue()
        case .afterAnotherSource:
            await model.pressBackToSource()
            await paste("Sally Ann", in: model)
            await model.pressBackToSource()
            model.choose(.photos)
            try await eventually { model.page == .photos }
            connection.isOffline = true
            await model.pressContinue()
        case .withNewAnswer:
            service.answer(page: 2, .tunes(["Lost Girl"]))
            await model.pressContinue()
        }
        try await eventually { model.page == .review }
        let reviewedPhotos = events("import_reviewed").count { $0["import_source"] == .string("photo") }
        #expect(reviewedPhotos == (way == .withNewAnswer ? 2 : 1))
        // The review opens without the second photo, and that is one more failure.
        let reasons = way == .withNewAnswer ? ["refused"] : ["refused", "offline"]
        #expect(failures == reasons.map { [.string("photo"), .string($0)] })
    }

    enum WayBackToAList: CaseIterable {
        case notNow, timesOutAgain, afterAnotherList, afterAnotherTable, readByAI, asFile, asTidyFile, asTableFile
        case afterAdd

        /// How many reviews the person saw, with the ones of other lists.
        var reviewCount: Int {
            switch self {
            case .notNow, .timesOutAgain: 1
            case .afterAnotherList, .readByAI, .asFile, .afterAdd: 2
            case .afterAnotherTable, .asTidyFile, .asTableFile: 3
            }
        }
    }

    /// The same tunes of the same list are one review, whatever the person did in between. Another
    /// source or another reader makes a new one.
    @Test(arguments: WayBackToAList.allCases)
    func theSameListIsReviewedOnce(way: WayBackToAList) async throws {
        let (service, connection) = (FakeImportService(), Connection())
        let model = try await opened(service, connection: connection)
        connection.isOffline = true
        await paste(Self.untidyList, in: model)
        #expect(model.page == .review)

        switch way {
        case .notNow:
            connection.isOffline = false
            model.back()
            await model.pressContinue()
            model.declineAI()
        case .timesOutAgain:
            connection.isOffline = false
            service.answerText(.failure(.timedOut))
            for count in 1...2 {
                model.back()
                await model.pressContinue()
                await press({ await model.allowAI() }, in: model)
                try await eventually { service.sentTexts.count == count && model.page == .review }
            }
        case .afterAnotherList:
            for text in ["Sally Ann", Self.untidyList, "Sally Ann"] {
                await model.pressBackToSource()
                await paste(text, in: model)
            }
        case .afterAnotherTable:
            for text in [Self.table, "Title\tKey\nAngeline the Baker\tD\nLost Girl\tG", Self.table] {
                await model.pressBackToSource()
                await paste(text, in: model)
                await model.pressContinue()
                #expect(model.page == .review)
            }
        case .readByAI:
            connection.isOffline = false
            model.back()
            await model.pressContinue()
            await press({ await model.allowAI() }, in: model)
        case .asFile:
            for _ in 1...2 { try await openFile("tunes.txt", Self.untidyList, in: model) }
        case .asTidyFile:
            // The other list has the same titles.
            for text in ["Sally Ann\nLost Girl", "Sally Ann (A)\nLost Girl", "Sally Ann\nLost Girl"] {
                try await openFile("tunes.txt", text, in: model)
                #expect(model.page == .review)
            }
        case .asTableFile:
            for text in ["Title,Key\nSally Ann,A", "Title,Key\nSally Ann,G", "Title,Key\nSally Ann,A"] {
                try await openFile("tunes.csv", text, in: model)
                await model.pressContinue()
                #expect(model.page == .review)
            }
        case .afterAdd:
            await press({ try? await model.add() }, in: model)
            await press({ model.importAnotherList() }, in: model)
            await paste(Self.untidyList, in: model)
        }
        try await eventually { model.page == .review }
        #expect(events("import_reviewed").count == way.reviewCount)
    }

    /// Each tab is a review of its own, and other columns make no new one. A file that is opened again is
    /// read again, so it counts again.
    @Test(arguments: [false, true])
    func eachTabIsReviewedOnce(isSheet: Bool) async throws {
        let model = try await opened()
        func open() async throws {
            if isSheet {
                let rows = [["Title", "Key"], ["Sally Ann", "A"]]
                let tabs = ["Fall", "Spring"].map { Workbook.Tab(name: $0, rows: rows) }
                let sheet = GoogleSheet(name: "Jam", workbook: Workbook(tabs: tabs, date1904: false))
                model.pickSheet = { _, _ in sheet }
                await model.pressBackToSource()
                model.choose(.googleSheets)
                await chooseSheet(in: model)
            } else {
                model.openFiles([SharedCases.root.appending(path: "import/workbooks/two-tabs.xlsx")])
            }
            if model.confirmsDiscard { model.discard() }
            try await eventually { model.page == .tab && !model.isReading }
        }
        try await open()
        for index in [0, 1, 0] {
            while model.page != .tab { model.back() }
            await model.chooseTab(try #require(model.workbook?.tabs[index]))
            await model.pressContinue()
            #expect(model.page == .review)
        }
        #expect(events("import_reviewed").count == 2)

        model.back()
        await model.setTarget(.dontImport, forColumn: 1)?.value
        await model.pressContinue()
        #expect(model.page == .review)
        #expect(events("import_reviewed").count == 2)

        try await open()
        await model.chooseTab(try #require(model.workbook?.tabs[0]))
        await model.pressContinue()
        #expect(events("import_reviewed").count == 3)
    }

    // MARK: Failures

    @Test(arguments: [
        (ImportFailure.offline, "offline"), (.refused, "refused"), (.timedOut, "timed_out"),
        (.notConfigured, "not_configured"), (.privatePlaylist, "private_playlist"), (.unreadable, "other"),
        (.other, "other"),
    ])
    func aPlaylistThatCannotBeReadIsReported(failure: ImportFailure, reason: String) async throws {
        let service = FakeImportService()
        service.answerPlaylist([.failure(failure)])
        let model = try await opened(service)
        await readPlaylist(in: model)
        try await eventually { model.playlistStopNote != nil || model.failure != nil }
        #expect(failures == [[.string("playlist"), .string(reason)]])
    }

    /// Three parts with no tracks, and a part that leads back to itself.
    @Test(arguments: [["1", "2", "3"], ["1", "1"]])
    func aPlaylistThatStopsInTheMiddleIsReported(positions: [String]) async throws {
        let service = FakeImportService()
        service.answerPlaylist(
            positions.map { .success(PlaylistPart(name: nil, tunes: [], nextPosition: $0)) }
                + [.success(PlaylistPart(name: nil, tunes: [FoundTune(title: "Too Early")], nextPosition: nil))])
        let model = try await opened(service)
        await readPlaylist(in: model)
        try await eventually { model.playlistStopNote != nil || model.review != nil }
        #expect(failures == [[.string("playlist"), .string("other")]])
    }

    @Test(
        arguments: [
            (GoogleSheetsError.offline, "offline"), (GoogleSheetsError.timedOut, "timed_out"),
            (GoogleSheetsError.refused, "refused"), (GoogleSheetsError.tooLarge, "unreadable_file"),
            (ImportTextError.tooLarge, "unreadable_file"),
            (ImportFile.ReadError.noTunes, "unreadable_file"), (GoogleSheetsError.other, "other"),
        ] as [(any Error, String)])
    func aSheetThatCannotBeReadIsReported(error: any Error, reason: String) async throws {
        let model = try await opened()
        model.pickSheet = { _, _ in throw error }
        model.choose(.googleSheets)
        await chooseSheet(in: model)
        #expect(failures == [[.string("google_sheets"), .string(reason)]])
    }

    /// What AI gave, and the reason that is reported. A page that failed says so itself, and a limit stops
    /// the pages after it.
    private nonisolated static let answersOfAI: [(FakeImportService.Answer, String)] = [
        (.failure(.refused), "refused"), (.failure(.timedOut), "timed_out"), (.failure(.unreadable), "other"),
        (.failure(.offline), "offline"), (.failure(.freeLimit), "free_limit"),
        (.failure(.dailyLimit), "daily_limit"), (.failure(.monthlyLimit), "monthly_limit"),
        (.failure(.notConfigured), "not_configured"), (.failure(.other), "other"), (.tunes([]), "unreadable_file"),
        (.failure(.noResponse(isTimeout: true)), "timed_out"), (.failure(.noResponse(isTimeout: false)), "other"),
    ]

    @Test(arguments: answersOfAI)
    func aPhotoThatCannotBeReadIsReported(answer: FakeImportService.Answer, reason: String) async throws {
        let service = FakeImportService()
        service.answer(page: 1, answer)
        let model = try await opened(service)
        try await addPhotos([Self.photo], in: model)
        await model.pressContinue()
        try await eventually { !model.photos.isReading }
        #expect(failures == [[.string("photo"), .string(reason)]])
    }

    /// The review shows what the rules of the device found, and it is one failure.
    @Test(arguments: answersOfAI, [false, true])
    func aListThatAIGaveNoTunesForIsReportedOnce(
        given: (answer: FakeImportService.Answer, reason: String), isFile: Bool
    ) async throws {
        let service = FakeImportService()
        service.answerText(given.answer)
        let model = try await opened(service)
        if isFile {
            try await openFile("tunes.txt", Self.untidyList, in: model)
        } else {
            await paste(Self.untidyList, in: model)
        }
        await press({ await model.allowAI() }, in: model)
        try await eventually { model.page == .review }
        #expect(failures == [[.string(isFile ? "file" : "paste"), .string(given.reason)]])

        // The same review again is no new read, and neither is the question before another try.
        model.back()
        await model.pressContinue()
        #expect(model.page != .paste && model.page != .file)
        #expect(failures.count == 1)
    }

    /// Its answer is kept, so nothing is read when the person comes back to it. One that comes after Back
    /// is reported once it shows.
    @Test(arguments: [FakeImportService.Answer.failure(.refused), .failure(.unreadable), .tunes([])], [false, true])
    func aKeptAnswerWithNoTunesIsReportedOnce(answer: FakeImportService.Answer, comesAfterBack: Bool) async throws {
        let service = FakeImportService()
        service.answerText(answer)
        if comesAfterBack { service.hold(FakeImportService.text) }
        let model = try await opened(service)
        await paste(Self.untidyList, in: model)
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.sentTexts.count == 1 }
        if comesAfterBack {
            model.back()
            service.release(FakeImportService.text)
            try await eventually { model.textReads.isEmpty }
            #expect(failures.isEmpty)
        } else {
            try await eventually { model.page == .review }
        }

        for text in ["Sally Ann", Self.untidyList, "Lost Girl", Self.untidyList] {
            await model.pressBackToSource()
            await paste(text, in: model)
            try await eventually { model.page == .review }
        }
        #expect(failures.count == 1)
        #expect(service.sentTexts.count == 1)
    }

    enum UnsentList: CaseIterable {
        case offline, noService, unknownAllowance, noReadsLeft, noFreeReads, tooLong, notNow, turnedOff
        case turnedOffInSettings

        /// Nil when the person chose this, so nothing failed.
        var reason: String? {
            switch self {
            case .offline: "offline"
            // The API gives no reads at all while it has no AI.
            case .noFreeReads: "not_configured"
            case .noService, .unknownAllowance: "other"
            case .noReadsLeft: "free_limit"
            case .tooLong: "unreadable_file"
            case .notNow, .turnedOff, .turnedOffInSettings: nil
            }
        }
    }

    /// A text file with no tunes is a failure of its own, also when the person did not want AI.
    @Test(arguments: UnsentList.allCases, [false, true])
    func aListThatCannotGoToAIIsReportedOnce(_ list: UnsentList, isFileWithNoTunes: Bool) async throws {
        let service = FakeImportService(
            used: list == .noReadsLeft ? 3 : 0, limit: list == .noFreeReads ? 0 : 3,
            isAllowanceKnown: list != .unknownAllowance)
        let connection = Connection()
        let model = try await opened(service, connection: connection)
        connection.isOffline = list == .offline || list == .turnedOffInSettings
        connection.hasService = list != .noService
        if list == .turnedOffInSettings {
            let userID = store.userID
            try await store.write { writer in try writer.setAIAllowed(clerkUserID: userID, allowed: false) }
        }
        // Each line is long too, as a list of short ones needs no AI.
        let more = (1...800).map {
            "\nand one more tune that we played there once and that nobody could name, which is number \($0)"
        }.joined()
        if list == .turnedOff { service.holdBeforeSend(FakeImportService.text) }
        let text = Self.untidyList + (list == .tooLong ? more : "")
        if isFileWithNoTunes {
            model.readList = { _ in ListRead(tunes: [], lineCount: 4) }
            try await openFile("tunes.txt", text, in: model)
        } else {
            await paste(text, in: model)
        }
        switch list {
        case .notNow: model.declineAI()
        case .turnedOff:
            await press({ await model.allowAI() }, in: model)
            try await eventually { service.askedPages.count == 1 }
            try await Commands(store: store).setAIAllowed(clerkUserID: store.userID, kind: .text, allowed: false)
            service.release(FakeImportService.text)
        case .offline, .noService, .unknownAllowance, .noReadsLeft, .noFreeReads, .tooLong, .turnedOffInSettings:
            break
        }
        if isFileWithNoTunes {
            try await eventually { model.failure == ImportCopy.noTunesInFile }
            #expect(failures == [[.string("file"), .string("unreadable_file")]])
            return
        }
        try await eventually { model.page == .review }
        #expect(failures == (list.reason.map { [[.string("paste"), .string($0)]] } ?? []))

        model.back()
        await model.pressContinue()
        if list != .unknownAllowance { #expect(model.page == .review) }
        #expect(failures.count == (list.reason == nil ? 0 : 1))
    }

    /// Without a network a request can fail in other ways first, also after the API answered.
    @Test func aReadThatLosesTheConnectionIsReportedAsOffline() async throws {
        let (service, connection) = (FakeImportService(), Connection())
        service.answer(page: 1, .failure(.unreadable))
        service.hold(1)
        let model = try await opened(service, connection: connection)
        try await addPhotos([Self.photo], in: model)
        await model.pressContinue()
        try await eventually { service.sentPages == [1] }
        connection.isOffline = true
        service.release(1)
        try await eventually { !model.photos.isReading }
        connection.isOffline = false

        await model.pressBackToSource()
        for error in [GoogleSheetsError.other, .timedOut] {
            model.pickSheet = { _, _ in
                await MainActor.run { connection.isOffline = true }
                throw error
            }
            model.choose(.googleSheets)
            await chooseSheet(in: model)
            connection.isOffline = false
        }
        #expect(failures == ["photo", "google_sheets", "google_sheets"].map { [.string($0), .string("offline")] })
    }

    /// Five photos that fail together are one failure to the person. Try Again is a new read.
    @Test(
        arguments: [
            (Array(repeating: .offline, count: 5), ["offline"]),
            (Array(repeating: .refused, count: 5), ["refused"]),
            ([.refused, .timedOut, .refused, .timedOut, .refused], ["refused", "timed_out"]),
        ] as [([ImportFailure], [String])])
    func eachReasonOfOneReadIsReportedOnce(answers: [ImportFailure], reasons: [String]) async throws {
        let service = FakeImportService()
        for (index, answer) in answers.enumerated() { service.answer(page: index + 1, .failure(answer)) }
        let model = try await opened(service)
        try await addPhotos(Array(repeating: Self.photo, count: answers.count), in: model)
        await model.pressContinue()
        try await eventually { !model.photos.isReading }
        #expect(failures.count == reasons.count)
        for reason in reasons { #expect(failures.contains([.string("photo"), .string(reason)])) }

        if model.canRetryPhotos {
            model.retryPhotos()
        } else {
            model.retryPage(try #require(model.photos.pages.first).id)
        }
        try await eventually { !model.photos.isReading }
        #expect(failures.count == reasons.count + 1)
        #expect(failures.last == [.string("photo"), .string(reasons[0])])
    }

    @Test(arguments: [(true, "offline"), (false, "other")])
    func photosWithNoWayToSendThemAreReported(isOffline: Bool, reason: String) async throws {
        let connection = Connection()
        let model = try await opened(connection: connection)
        try await addPhotos([Self.photo], in: model)
        connection.isOffline = isOffline
        connection.hasService = isOffline
        await model.pressContinue()
        #expect(failures == [[.string("photo"), .string(reason)]])
    }

    @Test func aPhotoOrAFileThatCannotBeOpenedIsReported() async throws {
        let model = try await opened()
        let broken = ChosenPhoto(name: "Broken") { throw CocoaError(.fileReadCorruptFile) }
        try await addPhotos([broken], in: model)
        try await eventually { model.failure != nil }
        // Its bytes are gone by the time it is read.
        model.openFiles([root.url.appending(path: "gone.jpg")])
        try await eventually { failures.count == 2 }
        model.back()
        try await openFile("tunes.txt", "\n \n", in: model)
        #expect(
            failures == ["photo", "photo", "file"].map { [.string($0), .string("unreadable_file")] })
    }

    /// Neither opens the page of files, so the source is the file and not the one that was chosen.
    @Test(arguments: [ImportSource.paste, .photos, .googleSheets, .playlistLink])
    func aFileThatIsNotTakenIsReported(on source: ImportSource) async throws {
        let model = try await opened()
        model.choose(source)
        try await eventually { model.page == source.page }
        model.openFiles([root.url.appending(path: "tunes.pdf")])
        model.filePickerFailed(CocoaError(.fileReadNoPermission))
        #expect(model.failure != nil)
        #expect(failures == Array(repeating: [.string("file"), .string("unreadable_file")], count: 2))
        #expect(chosenSources == [.string(source.kind.rawValue)])

        // Each of these can be read, only not together.
        model.openFiles(["a.csv", "b.csv"].map { root.url.appending(path: $0) })
        #expect(model.failure == ImportCopy.oneFileOnly)
        #expect(failures == Array(repeating: [.string("file"), .string("unreadable_file")], count: 3))
    }

    enum PhotosDrop: CaseIterable {
        case offline, noService, noReadsLeft, dayIsOver, dayIsOverOnPhotos

        var reason: String {
            switch self {
            case .offline: "offline"
            case .noService: "other"
            case .noReadsLeft: "free_limit"
            case .dayIsOver, .dayIsOverOnPhotos: "daily_limit"
            }
        }
    }

    @Test(arguments: PhotosDrop.allCases)
    func droppedPhotosThatCannotBeTakenAreReported(_ drop: PhotosDrop) async throws {
        let (service, connection) = (FakeImportService(used: drop == .noReadsLeft ? 3 : 0, limit: 3), Connection())
        let model = try await opened(service, connection: connection)
        connection.isOffline = drop == .offline
        connection.hasService = drop != .noService
        if drop.reason == "daily_limit" { model.reads.meet(.dailyLimit, reading: .photos) }
        if drop == .dayIsOverOnPhotos {
            model.reads.forgetLastingLimitOnPhotos()
            try await addPhotos([Self.photo], in: model)
            model.reads.meet(.dailyLimit, reading: .photos)
        }
        model.openFiles([root.url.appending(path: "page.jpg")])
        #expect(failures == [[.string("photo"), .string(drop.reason)]])
        #expect(chosenSources.count == (drop == .dayIsOverOnPhotos ? 1 : 0))
    }

    /// Continue is off for these, and Return on a keyboard is still a try.
    @Test(arguments: [("Sally Ann", 1), ("https://example.com/list", 1), ("", 0)])
    func aLinkThatIsNoPlaylistIsReported(link: String, count: Int) async throws {
        let service = FakeImportService()
        let model = try await opened(service)
        model.choose(.playlistLink)
        model.playlist = link
        await model.pressContinue()
        #expect(model.page == .link)
        #expect(failures == Array(repeating: [.string("playlist"), .string("other")], count: count))
        #expect(service.playlistRequests.isEmpty)
    }

    @Test func aTextThatIsTooLargeIsReported() async throws {
        let model = try await opened()
        model.readList = { _ in throw ImportTextError.tooLarge }
        await paste("Sally Ann", in: model)
        #expect(failures == [[.string("paste"), .string("unreadable_file")]])
    }

    /// The read of a photo or a text goes on after Back, and the one of a playlist starts again.
    @Test(arguments: [ImportSource.photos, .paste, .playlistLink])
    func aReadThatThePersonCameBackToIsReportedOnce(source: ImportSource) async throws {
        let service = FakeImportService()
        service.answer(page: 1, .failure(.timedOut))
        service.answerText(.failure(.timedOut))
        service.answerPlaylist([.failure(.timedOut), .failure(.timedOut)])
        service.hold(FakeImportService.text, 1)
        service.holdPlaylist()
        let model = try await opened(service)
        switch source {
        case .photos:
            try await addPhotos([Self.photo], in: model)
            await model.pressContinue()
        case .paste:
            await paste(Self.untidyList, in: model)
            await press({ await model.allowAI() }, in: model)
        default: await readPlaylist(in: model)
        }
        try await eventually { service.sentPages.count + service.sentTexts.count + service.playlistRequests.count == 1 }
        model.back()
        #expect(model.page == source.page)
        await model.pressContinue()
        #expect(model.page == .reading)
        service.release(FakeImportService.text, 1)
        service.releasePlaylist()
        try await eventually { !failures.isEmpty && !model.isReading && !model.photos.isReading }
        #expect(failures == [[.string(source.kind.rawValue), .string("timed_out")]])
    }

    /// The person sees no failure in any of these.
    @Test func leavingAReadReportsNoFailure() async throws {
        let service = FakeImportService()
        service.answerText(.failure(.timedOut))
        service.answer(page: 1, .failure(.timedOut))
        service.hold(FakeImportService.text, 1)
        let model = try await opened(service)
        model.pickSheet = { _, _ in nil }
        model.choose(.googleSheets)
        await chooseSheet(in: model)
        model.back()

        service.answerPlaylist([.failure(.offline)])
        service.holdPlaylist()
        await readPlaylist(in: model)
        try await eventually { service.playlistRequests.count == 1 }
        model.back()
        service.releasePlaylist()
        model.back()

        await paste(Self.untidyList, in: model)
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.sentTexts.count == 1 }
        model.back()
        service.release(FakeImportService.text)
        try await eventually { model.textReads.isEmpty }

        await model.pressBackToSource()
        try await addPhotos([Self.photo], in: model)
        await model.pressContinue()
        try await eventually { service.sentPages == [1] }
        model.back()
        service.release(1)
        try await eventually { !model.photos.isReading }

        // A photo that is still opened belongs to the page that the person left.
        let (opening, open) = AsyncStream.makeStream(of: Void.self)
        model.addPhotos([
            ChosenPhoto(name: "Broken") {
                for await _ in opening {}
                throw CocoaError(.fileReadCorruptFile)
            }
        ])
        model.back()
        open.finish()
        try await eventually { !model.photos.isPreparing && model.failure != nil }
        #expect(failures.isEmpty)
    }

    // MARK: Answers about AI

    @Test(arguments: [true, false])
    func theAnswerAboutAIIsReported(isAllowed: Bool) async throws {
        let model = try await opened(allowsPhotos: false)
        func answer() async {
            if isAllowed { await press({ await model.allowAI() }, in: model) } else { model.declineAI() }
        }
        model.choose(.photos)
        try await eventually { model.page == .permission(.photos) }
        await answer()
        try await eventually { model.page != .permission(.photos) }

        await model.pressBackToSource()
        await paste(Self.untidyList, in: model)
        #expect(model.page == .permission(.text))
        await answer()
        try await eventually { model.page == .review }

        #expect(
            events("ai_reading_answered") == [
                ["kind": .string("photos"), "allowed": .bool(isAllowed)],
                ["kind": .string("text"), "allowed": .bool(isAllowed)],
            ])
    }
}

extension ImportModel {
    fileprivate func pressBackToSource() async {
        while page != .source { back() }
    }
}
