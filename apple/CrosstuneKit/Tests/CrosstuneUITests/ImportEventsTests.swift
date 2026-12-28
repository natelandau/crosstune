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

    private final class Connection {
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

    @Test func aDroppedFileIsAChoiceInEveryNewImport() async throws {
        let model = try await opened()
        for _ in 1...2 {
            try await openFile("tunes.txt", "Sally Ann \(UUID())", in: model)
            await press({ try? await model.add() }, in: model)
        }
        #expect(chosenSources == [.string("file"), .string("file")])

        await press({ model.importAnotherList() }, in: model)
        model.choose(.file)
        #expect(chosenSources.count == 3)
    }

    // MARK: The reader

    enum Reading: CaseIterable {
        case list, links, table, textWithAI, textWithNoAnswer, textFile, tableFile, sheet, playlist, pastedPlaylist
        case photo

        var expected: [String] {
            switch self {
            case .list: ["paste", "plain"]
            case .links: ["paste", "links"]
            case .table: ["paste", "table"]
            case .textWithAI: ["paste", "ai"]
            case .textWithNoAnswer: ["paste", "plain"]
            case .textFile: ["file", "plain"]
            case .tableFile: ["file", "table"]
            case .sheet: ["google_sheets", "table"]
            case .playlist: ["playlist", "playlist"]
            case .pastedPlaylist: ["paste", "playlist"]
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

    /// A page that failed says so itself, and a limit stops the pages after it.
    @Test(arguments: [
        (ImportFailure.refused, "refused"), (.timedOut, "timed_out"), (.unreadable, "other"), (.offline, "offline"),
        (.freeLimit, "free_limit"), (.dailyLimit, "daily_limit"), (.monthlyLimit, "monthly_limit"),
        (.notConfigured, "not_configured"),
    ])
    func aPhotoThatCannotBeReadIsReported(failure: ImportFailure, reason: String) async throws {
        let service = FakeImportService()
        service.answer(page: 1, .failure(failure))
        let model = try await opened(service)
        try await addPhotos([Self.photo], in: model)
        await model.pressContinue()
        try await eventually { !model.photos.isReading }
        #expect(failures == [[.string("photo"), .string(reason)]])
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
        model.back()
        try await openFile("tunes.txt", "\n \n", in: model)
        #expect(
            failures == [
                [.string("photo"), .string("unreadable_file")], [.string("file"), .string("unreadable_file")],
            ])
    }

    /// Neither opens the page of files, so the source is the file and not the one that was chosen.
    @Test func aFileThatIsNotTakenIsReported() async throws {
        let model = try await opened()
        model.choose(.paste)
        model.openFiles([root.url.appending(path: "tunes.pdf")])
        model.filePickerFailed(CocoaError(.fileReadNoPermission))
        #expect(model.failure != nil)
        #expect(failures == Array(repeating: [.string("file"), .string("unreadable_file")], count: 2))
        #expect(chosenSources == [.string("paste")])

        // Each of these can be read, only not together.
        model.openFiles(["a.csv", "b.csv"].map { root.url.appending(path: $0) })
        #expect(model.failure == ImportCopy.oneFileOnly)
        #expect(failures.count == 2)
    }

    @Test func aTextThatIsTooLargeIsReported() async throws {
        let model = try await opened()
        model.readList = { _ in throw ImportTextError.tooLarge }
        await paste("Sally Ann", in: model)
        #expect(failures == [[.string("paste"), .string("other")]])
    }

    /// The person sees no failure in any of these.
    @Test func leavingAReadReportsNoFailure() async throws {
        let service = FakeImportService()
        service.answerText(.failure(.timedOut))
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

        // The review shows what the device found.
        await paste(Self.untidyList, in: model)
        await press({ await model.allowAI() }, in: model)
        try await eventually { model.page == .review }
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
