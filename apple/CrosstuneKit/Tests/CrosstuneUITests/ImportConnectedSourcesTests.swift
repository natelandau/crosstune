import CoreGraphics
import CrosstuneAnalytics
import CrosstuneStore
import CrosstuneSync
import CrosstuneTestSupport
import Foundation
import GRDB
import Synchronization
import Testing

@testable import CrosstuneCommands
@testable import CrosstuneUI

/// How a playlist and a Google Sheet, which only a connection can read, lead to the review.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct ImportConnectedSourcesTests {
    private nonisolated static let link = "https://music.apple.com/us/playlist/jam/pl.abc123"
    private nonisolated static let tidalLink = "https://tidal.com/playlist/12345678-1234-1234-1234-123456789abc"

    private let root = TemporaryRoot()
    private let store: CrosstuneStore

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
        googleClientID: String? = "test.apps.googleusercontent.com"
    ) async throws -> ImportModel {
        try await store.write { writer in
            try writer.put(
                UserSettings(
                    id: settingsID(clerkUserID: store.userID), createdAt: noon, audioQuality: "standard",
                    instruments: ["violin"], newTuneGenre: "Bluegrass", newTuneStatus: "learning"),
                at: noon)
        }
        return ImportModel(
            store: store, analytics: .noop, entry: .settings, googleClientID: googleClientID,
            isOffline: { connection.isOffline }, isAccountOpen: { connection.hasService },
            importService: { connection.hasService ? service : nil })
    }

    // MARK: Playlists

    /// A model after Continue on the page of ``link``.
    private func reading(
        _ service: FakeImportService, connection: Connection = Connection()
    ) async throws -> ImportModel {
        let model = try await opened(service, connection: connection)
        model.choose(.playlistLink)
        model.playlist = " \(Self.link)\n"
        await model.pressContinue()
        return model
    }

    nonisolated private static func part(
        _ titles: [String], name: String? = nil, next: String? = nil
    ) -> Result<PlaylistPart, ImportFailure> {
        .success(PlaylistPart(name: name, tunes: titles.map { FoundTune(title: $0) }, nextPosition: next))
    }

    private func titles(_ model: ImportModel) -> [String]? { model.review?.rows.map(\.tune.title) }

    private func positions(_ service: FakeImportService) -> [String?] { service.playlistRequests.map(\.position) }

    @Test("the playlist waits and goes on")
    func thePlaylistWaitsAndGoesOn() async throws {
        let service = FakeImportService()
        let track = FoundTune(
            title: "Sally Ann", performer: "Barry Shultz", links: [FoundLink(url: "https://tracks.example/1")])
        service.answerPlaylist([
            .success(PlaylistPart(name: nil, tunes: [track], nextPosition: "a")),
            Self.part(["Cluck Old Hen"], next: "b"), Self.part(["Lost Girl"]),
        ])
        service.holdPlaylist()
        let model = try await reading(service)
        #expect(model.page == .reading)
        #expect(model.review == nil)

        service.releasePlaylist()
        try await eventually { model.page == .review }
        #expect(service.playlistRequests.map(\.link) == [Self.link, Self.link, Self.link])
        #expect(positions(service) == [nil, "a", "b"])
        #expect(titles(model) == ["Sally Ann", "Cluck Old Hen", "Lost Girl"])
        let first = try #require(model.review?.rows.first).tune
        #expect(first.links == track.links)
        #expect(first.performer == "Barry Shultz")
        #expect(first.learnedFromNames.isEmpty)
    }

    @Test(arguments: [
        ([nil, "Old Time Jam", "Another"], "Old Time Jam"), ([" Fall Jam \n", nil], "Fall Jam"), ([nil, " "], nil),
    ])
    func aNewListTakesTheFirstNameOfThePlaylist(names: [String?], expected: String?) async throws {
        let nameBefore = ImportCopy.listName(on: .now)
        let service = FakeImportService()
        service.answerPlaylist(
            names.enumerated().map { index, name in
                Self.part(["Tune \(index)"], name: name, next: index < names.count - 1 ? "\(index)" : nil)
            })
        let model = try await reading(service)
        try await eventually { model.page == .review }
        // The day can change during the test.
        let expectedNames = expected.map { [$0] } ?? [nameBefore, ImportCopy.listName(on: .now)]
        let review = try #require(model.review)
        #expect(expectedNames.contains(review.listName))
        #expect(review.isEdited == false)
    }

    @Test func threeEmptyPartsInARowStopThePlaylist() async throws {
        let service = FakeImportService()
        service.answerPlaylist([
            Self.part(["Sally Ann"], next: "1"), Self.part([], next: "2"), Self.part([], next: "3"),
            Self.part(["Lost Girl"], next: "4"), Self.part([], next: "5"), Self.part([], next: "6"),
            Self.part([], next: "7"), Self.part(["Too Early"]),
        ])
        let model = try await reading(service)
        try await eventually { model.playlistStopNote != nil || model.review != nil }
        #expect(model.playlistStopNote != nil)
        #expect(model.review == nil)
        #expect(service.playlistRequests.count == 7)

        // Two more are no reason to stop: the count starts again.
        service.answerPlaylist([Self.part([], next: "8"), Self.part([], next: "9"), Self.part(["Sandy Boys"])])
        model.retryPlaylist()
        try await eventually { model.page == .review }
        #expect(positions(service).suffix(3) == ["7", "8", "9"])
        #expect(titles(model) == ["Sally Ann", "Lost Girl", "Sandy Boys"])
    }

    @Test func aThirdEmptyPartThatIsTheLastEndsThePlaylist() async throws {
        let service = FakeImportService()
        service.answerPlaylist([
            Self.part(["Sally Ann"], next: "1"), Self.part([], next: "2"), Self.part([], next: "3"), Self.part([]),
        ])
        let model = try await reading(service)
        try await eventually { model.page == .review }
        #expect(titles(model) == ["Sally Ann"])
    }

    /// The second case comes back to a position from before the last one.
    @Test(arguments: [["a", "a"], ["a", "b", "a"]])
    func aPositionThatComesAgainStopsThePlaylist(positions: [String]) async throws {
        let service = FakeImportService()
        service.answerPlaylist(
            positions.enumerated().map { Self.part(["Tune \($0)"], next: $1) } + [Self.part(["Too Early"])])
        let model = try await reading(service)
        try await eventually { model.playlistStopNote != nil || model.review != nil }
        #expect(model.playlistStopNote != nil)
        #expect(service.playlistRequests.count == positions.count)

        // The last part is read again, so its tunes are not in the review twice.
        let last = "Tune \(positions.count - 1)"
        service.answerPlaylist([Self.part([last])])
        model.retryPlaylist()
        try await eventually { model.page == .review }
        #expect(titles(model) == positions.indices.map { "Tune \($0)" })
    }

    @Test(arguments: [
        (["Sally Ann", "Sally Ann", "Sally Ann"], ImportCopy.tracksWithSameName(3)),
        (["Sally Ann", "Sally Ann", "Lost Girl", "Lost Girl"], ImportCopy.sameNameInList(2)),
    ])
    func aPlaylistSaysHowManyTracksShareItsOneRepeatedName(tracks: [String], reason: String) async throws {
        let service = FakeImportService()
        service.answerPlaylist([Self.part(tracks)])
        let model = try await reading(service)
        try await eventually { model.page == .review }
        let review = try #require(model.review)
        #expect(review.sameNameReasons(for: review.questions) == [reason])
    }

    @Test func aPastedListCountsItsTunesAndNoTracks() async throws {
        let model = try await opened()
        model.choose(.paste)
        model.text = "Sally Ann\nSally Ann\nSally Ann"
        await model.pressContinue()
        let review = try #require(model.review)
        #expect(review.sameNameReasons(for: review.questions) == [ImportCopy.sameNameInList(2)])
    }

    /// Two of these hold exactly as many as one import adds, and one of those goes on after them.
    @Test(arguments: [(499, 2, "2", true), (300, 200, "2", true), (300, 200, nil, false)])
    func aLongPlaylistStopsAtTheMostOfOneImport(
        first: Int, second: Int, next: String?, isCut: Bool
    ) async throws {
        let service = FakeImportService()
        service.answerPlaylist([
            Self.part((1...first).map { "First \($0)" }, next: "1"),
            Self.part((1...second).map { "Second \($0)" }, next: next), Self.part(["Not Read"]),
        ])
        let model = try await reading(service)
        try await eventually { model.page == .review }
        #expect(service.playlistRequests.count == 2)
        #expect(model.review?.rows.count == importTuneLimit)
        #expect(((model.review?.dropped ?? 0) > 0) == isCut)
    }

    /// A model on the page of a playlist that stopped after "Sally Ann".
    private func stoppedPlaylist(_ service: FakeImportService) async throws -> ImportModel {
        service.answerPlaylist([Self.part(["Sally Ann"], next: "a"), .failure(.timedOut)])
        let model = try await reading(service)
        try await eventually { model.playlistStopNote != nil }
        return model
    }

    @Test(arguments: [false, true])
    func thePartOfAPlaylistThatWasReadLeadsToTheReviewAndBack(isEdited: Bool) async throws {
        let service = FakeImportService()
        let model = try await stoppedPlaylist(service)
        #expect(model.tunesOfStoppedPlaylist == 1)
        await model.continueWithPartOfPlaylist()
        #expect(model.page == .review)
        if isEdited { model.review?.setTitle("Sally Ann Johnson", row: "row-0") }
        let kept = [isEdited ? "Sally Ann Johnson" : "Sally Ann"]
        #expect(titles(model) == kept)

        model.back()
        #expect(model.page == .reading)
        #expect(model.tunesOfStoppedPlaylist == 1)
        await model.continueWithPartOfPlaylist()
        #expect(titles(model) == kept)

        model.back()
        model.back()
        #expect(model.page == .link)
        await model.pressContinue()
        #expect(model.page == .reading)
        #expect(model.tunesOfStoppedPlaylist == 1)
        #expect(positions(service) == [nil, "a"])

        service.answerPlaylist([Self.part(["Lost Girl"])])
        model.retryPlaylist()
        #expect(model.confirmsDiscard == isEdited)
        if isEdited {
            model.confirmsDiscard = false
            #expect(positions(service) == [nil, "a"])
            #expect(titles(model) == kept)
            model.retryPlaylist()
            model.discard()
        }
        try await eventually { model.page == .review }
        #expect(positions(service) == [nil, "a", "a"])
        #expect(titles(model) == ["Sally Ann", "Lost Girl"])
        model.back()
        #expect(model.page == .link)
    }

    @Test func aPartThatWasAddedIsGoneFromTheNextImport() async throws {
        let model = try await stoppedPlaylist(FakeImportService())
        await model.continueWithPartOfPlaylist()
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(model.page == .done(added: 1, merged: 0))
        #expect(model.playlistRead == nil)
        #expect(model.hasSomethingToLose == false)
    }

    @Test(arguments: [false, true])
    func aPastedListKeepsALinkThatIsStillToImport(isPartRead: Bool) async throws {
        let model: ImportModel
        if isPartRead {
            model = try await stoppedPlaylist(FakeImportService())
            model.back()
        } else {
            model = try await opened()
            model.choose(.playlistLink)
            model.playlist = Self.link
        }
        model.back()
        model.choose(.paste)
        model.text = "Cluck Old Hen"
        await model.pressContinue()
        #expect(model.page == .review)
        #expect(titles(model) == ["Cluck Old Hen"])
        #expect(model.reviewsPartOfPlaylist == false)

        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(model.text.isEmpty)
        #expect(model.playlistAddress == Self.link)
        #expect(model.playlistRead?.tunes.map(\.title) == (isPartRead ? ["Sally Ann"] : nil))
    }

    @Test("a pasted link goes with its own playlist only", arguments: [true, false])
    func aPastedLinkGoesWithItsOwnPlaylistOnly(isSameLink: Bool) async throws {
        let service = FakeImportService()
        service.answerPlaylist([Self.part(["Sally Ann"])])
        let model = try await opened(service)
        let pasted = isSameLink ? " \(Self.link)\n" : "https://music.apple.com/us/playlist/another/pl.another456"
        model.choose(.paste)
        model.text = pasted
        await model.pressContinue()
        #expect(model.page == .link)
        model.playlist = Self.link
        await model.pressContinue()
        try await eventually { model.page == .review }

        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(model.playlist.isEmpty)
        #expect(model.text == (isSameLink ? "" : pasted))
    }

    @Test(arguments: [ImportFailure.offline, .timedOut, .notConfigured, .privatePlaylist, .other])
    func aPartOfAPlaylistIsNeverShownAsTheWhole(failure: ImportFailure) async throws {
        let service = FakeImportService()
        service.answerPlaylist([Self.part(["Sally Ann"], next: "a"), .failure(failure)])
        let model = try await reading(service)
        try await eventually { model.playlistStopNote != nil }
        #expect(model.page == .reading)
        #expect(model.review == nil)
        #expect(model.showsContinue == false)
        #expect(model.playlistStopNote == ImportCopy.playlistPartlyRead)

        service.answerPlaylist([Self.part(["Lost Girl"])])
        model.retryPlaylist()
        #expect(model.playlistStopNote == nil)
        try await eventually { model.page == .review }
        #expect(positions(service) == [nil, "a", "a"])
        #expect(titles(model) == ["Sally Ann", "Lost Girl"])
    }

    @Test(arguments: [
        (ImportFailure.offline, ImportCopy.offline), (.timedOut, ImportCopy.musicServiceTimedOut),
        (.notConfigured, ImportCopy.playlistsUnavailable), (.other, ImportCopy.playlistNotRead),
        (.noResponse(isTimeout: true), ImportCopy.musicServiceTimedOut),
        (.noResponse(isTimeout: false), ImportCopy.playlistNotRead),
    ])
    func aPlaylistWithNoTunesYetSaysWhyItStopped(failure: ImportFailure, note: String) async throws {
        let service = FakeImportService()
        service.answerPlaylist([.failure(failure)])
        let model = try await reading(service)
        try await eventually { model.playlistStopNote != nil }
        #expect(model.playlistStopNote == note)
        #expect(model.tunesOfStoppedPlaylist == nil)
    }

    @Test func aPrivatePlaylistLeadsBackToItsLink() async throws {
        let service = FakeImportService()
        service.answerPlaylist([.failure(.privatePlaylist)])
        let model = try await reading(service)
        try await eventually { model.failure == ImportCopy.privatePlaylist }
        #expect(model.page == .link)
        #expect(model.isReading == false)

        service.answerPlaylist([Self.part(["Sally Ann"])])
        await model.pressContinue()
        try await eventually { model.page == .review }
    }

    nonisolated static let playlistPages: [(link: String, isOffline: Bool, hasService: Bool, note: String?)] = [
        ("https://open.spotify.com/playlist/37i9dQZF1DX", false, true, ImportCopy.spotifyComingSoon),
        ("Sally Ann", false, true, ImportCopy.pastePlaylistLink),
        (" \n", false, true, nil),
        (link, true, true, ImportCopy.offline),
        (link, false, false, ImportCopy.photosAndLinksUnavailable),
    ]

    @Test(arguments: playlistPages)
    func aPlaylistThatCannotBeReadIsNeverSent(
        link: String, isOffline: Bool, hasService: Bool, note: String?
    ) async throws {
        let service = FakeImportService()
        let connection = Connection()
        let model = try await opened(service, connection: connection)
        model.choose(.playlistLink)
        model.playlist = link
        connection.isOffline = isOffline
        connection.hasService = hasService
        #expect(model.playlistNote == note)
        // A screen reader would say it over the first letters that the person types.
        #expect(model.spokenPlaylistNote == (note == ImportCopy.pastePlaylistLink ? nil : note))
        #expect(model.isReadyToContinue == false)
        await model.pressContinue()
        #expect(model.page == .link)
        #expect(service.playlistRequests.isEmpty)
    }

    @Test func backStopsAPlaylistAndContinueGoesOnFromThere() async throws {
        let service = FakeImportService()
        service.answerPlaylist([Self.part(["Sally Ann"], next: "a")])
        let model = try await reading(service)
        try await eventually { model.playlistStopNote != nil }
        service.holdPlaylist()
        service.answerPlaylist([Self.part(["Not Kept"], next: "b")])
        model.retryPlaylist()
        try await eventually { service.playlistRequests.count == 3 }

        model.back()
        #expect(model.page == .link)
        #expect(model.isReading == false)
        service.releasePlaylist()
        service.answerPlaylist([Self.part(["Lost Girl"])])
        await model.pressContinue()
        try await eventually { model.page == .review }
        #expect(positions(service).last == "a")
        #expect(titles(model) == ["Sally Ann", "Lost Girl"])
    }

    @Test func anotherAccountReadsNoMoreOfThePlaylist() async throws {
        let service = FakeImportService()
        let connection = Connection()
        service.answerPlaylist([Self.part(["Sally Ann"], next: "a"), Self.part(["Lost Girl"])])
        service.holdPlaylist()
        let model = try await reading(service, connection: connection)
        try await eventually { service.playlistRequests.count == 1 }
        connection.hasService = false
        service.releasePlaylist()
        try await eventually { model.playlistStopNote != nil }
        #expect(service.playlistRequests.count == 1)
        #expect(model.playlistStopNote == ImportCopy.playlistPartlyRead)
    }

    @Test func aPlaylistWithNoServiceToReadItSaysThatNothingCanBeRead() async throws {
        let (service, connection) = (FakeImportService(), Connection())
        service.answerPlaylist([Self.part([], next: "a")])
        service.holdPlaylist()
        let model = try await reading(service, connection: connection)
        try await eventually { service.playlistRequests.count == 1 }
        connection.hasService = false
        service.releasePlaylist()
        try await eventually { model.playlistStopNote != nil }
        #expect(model.playlistStopNote == ImportCopy.photosAndLinksUnavailable)
    }

    @Test func theSameLinkKeepsTheReviewAndAnotherAsksFirst() async throws {
        let service = FakeImportService()
        service.answerPlaylist([Self.part(["Sally Ann"]), Self.part(["Lost Girl"])])
        let model = try await reading(service)
        try await eventually { model.page == .review }
        model.review?.setTitle("Sally Ann Johnson", row: "row-0")
        model.back()
        #expect(model.page == .link)
        await model.pressContinue()
        #expect(titles(model) == ["Sally Ann Johnson"])
        #expect(service.playlistRequests.count == 1)

        model.back()
        model.playlist = Self.tidalLink
        await model.pressContinue()
        #expect(model.confirmsDiscard)
        #expect(service.playlistRequests.count == 1)
        model.discard()
        try await eventually { titles(model) == ["Lost Girl"] }
    }

    // MARK: Google Sheets

    /// Stands in for the choice of a sheet at Google. No test opens Google's page.
    private final class GooglePicker: Sendable {
        private struct State {
            var answer: Result<GoogleSheet?, any Error> = .success(nil)
            var isHeld = false
            var waiter: CheckedContinuation<Void, Never>?
            var pickCount = 0
        }

        private let state = Mutex(State())

        var pickCount: Int { state.withLock { $0.pickCount } }

        func answer(_ answer: Result<GoogleSheet?, any Error>) { state.withLock { $0.answer = answer } }
        func hold() { state.withLock { $0.isHeld = true } }
        func release() {
            state.withLock { state in
                state.isHeld = false
                state.waiter?.resume()
                state.waiter = nil
            }
        }

        func pick() async throws -> GoogleSheet? {
            await withCheckedContinuation { continuation in
                state.withLock { state in
                    state.pickCount += 1
                    if state.isHeld { state.waiter = continuation } else { continuation.resume() }
                }
            }
            return try state.withLock { $0.answer }.get()
        }
    }

    private static func sheet(_ tabs: [String: [[String]]]) -> GoogleSheet {
        GoogleSheet(
            name: "Jam",
            workbook: Workbook(
                tabs: tabs.sorted { $0.key < $1.key }.map { Workbook.Tab(name: $0.key, rows: $0.value) },
                date1904: false))
    }

    private static let tunesTab = [["Title", "Key"], ["Sally Ann", "A"], ["Lost Girl", "G"]]

    /// A model on the page of Google Sheets, whose main button takes a press.
    private func onSheets(_ picker: GooglePicker, connection: Connection = Connection()) async throws -> ImportModel {
        let model = try await opened(connection: connection)
        model.pickSheet = { _, _ in try await picker.pick() }
        model.choose(.googleSheets)
        model.readyMainButton(after: model.mainButtonWait)
        return model
    }

    private func chooseSheet(in model: ImportModel, isStrayPress: Bool = false) async {
        await model.chooseGoogleSheet(isStrayPress: isStrayPress) { page, _ in page }
    }

    @Test func aGoogleSheetOpensItsTabsOrItsOnlyTable() async throws {
        let picker = GooglePicker()
        let model = try await onSheets(picker)
        picker.answer(.success(Self.sheet(["Fall": Self.tunesTab, "Empty": []])))
        await chooseSheet(in: model)
        #expect(model.page == .columns)
        await model.pressContinue()
        #expect(titles(model) == ["Sally Ann", "Lost Girl"])

        model.back()
        model.back()
        #expect(model.page == .sheets)
        model.readyMainButton(after: model.mainButtonWait)
        picker.answer(.success(Self.sheet(["Fall": Self.tunesTab, "Spring": [["Title"], ["Sandy Boys"]]])))
        await chooseSheet(in: model)
        #expect(model.page == .tab)
        #expect(model.workbook?.name == "Jam")
    }

    @Test func leavingGoogleWithNoSheetStaysOnThePage() async throws {
        let picker = GooglePicker()
        let model = try await onSheets(picker)
        await chooseSheet(in: model)
        #expect(picker.pickCount == 1)
        #expect(model.page == .sheets)
        #expect(model.failure == nil)
        #expect(model.isReading == false)
    }

    /// Google's window can stay open over the import after the person leaves its page.
    @Test(arguments: [true, false])
    func aSheetChosenAfterThePersonLeftOpensNoPage(isClosing: Bool) async throws {
        let picker = GooglePicker()
        picker.answer(.success(Self.sheet(["Fall": Self.tunesTab])))
        picker.hold()
        let model = try await onSheets(picker)
        let choice = Task { await chooseSheet(in: model) }
        try await eventually { picker.pickCount == 1 }
        // A second press opens no second window, and a dropped file takes the place of nothing.
        await chooseSheet(in: model)
        #expect(picker.pickCount == 1)
        #expect(model.canOpenFiles == false)

        if isClosing { model.requestClose() } else { model.back() }
        #expect(model.isReading == false)
        picker.release()
        await choice.value
        #expect(model.page == (isClosing ? .sheets : .source))
        #expect(model.isClosed == isClosing)
        #expect(model.columns == nil)
        #expect(model.failure == nil)
    }

    /// Google's window can cover the whole sheet, which then only disappears.
    @Test func googlesWindowOverTheSheetStopsNothing() async throws {
        let picker = GooglePicker()
        picker.answer(.success(Self.sheet(["Fall": Self.tunesTab])))
        picker.hold()
        let model = try await onSheets(picker)
        model.photos.add([Self.photo]) { _ in }
        try await eventually { !model.photos.isPreparing }
        let choice = Task { await chooseSheet(in: model) }
        try await eventually { picker.pickCount == 1 }
        model.sheetDidClose(platformCoversSheets: true)
        #expect(model.isReading)
        #expect(model.photos.pages.count == 1)
        picker.release()
        await choice.value
        #expect(model.page == .columns)

        model.sheetDidClose(platformCoversSheets: true)
        #expect(model.photos.pages.isEmpty)
    }

    /// Nothing covers a whole sheet on the Mac, and the sheet of a changed account is gone everywhere.
    @Test(arguments: [(false, false), (true, true)])
    func aSheetThatIsGoneUnderGooglesWindowStopsTheRead(
        platformCoversSheets: Bool, changesAccount: Bool
    ) async throws {
        let picker = GooglePicker()
        picker.answer(.success(Self.sheet(["Fall": Self.tunesTab])))
        picker.hold()
        let connection = Connection()
        let model = try await onSheets(picker, connection: connection)
        model.photos.add([Self.photo]) { _ in }
        try await eventually { !model.photos.isPreparing }
        let choice = Task { await chooseSheet(in: model) }
        try await eventually { picker.pickCount == 1 }
        connection.hasService = !changesAccount
        model.sheetDidClose(platformCoversSheets: platformCoversSheets)
        #expect(model.isReading == false)
        #expect(model.photos.pages.isEmpty)
        picker.release()
        await choice.value
        #expect(model.page == (changesAccount ? .source : .sheets))
    }

    /// A window that shows no catalog, as Settings on the Mac, stays when the account changes.
    @Test func theImportOfAChangedAccountClosesWhileItsSheetIsRead() async throws {
        let picker = GooglePicker()
        picker.answer(.success(Self.sheet(["Fall": Self.tunesTab])))
        picker.hold()
        let connection = Connection()
        let model = try await onSheets(picker, connection: connection)
        let choice = Task { await chooseSheet(in: model) }
        try await eventually { picker.pickCount == 1 }
        model.closeIfAccountClosed()
        #expect(model.isClosed == false)

        connection.hasService = false
        model.closeIfAccountClosed()
        #expect(model.isClosed)
        picker.release()
        await choice.value
        #expect(model.page == .source)
    }

    /// The text that the first person gave is on its way, and the review is of another one.
    @Test(arguments: [false, true], [false, true])
    func nothingOfTheFirstPersonStaysOnceTheAccountChanged(isSent: Bool, closesItself: Bool) async throws {
        let (service, connection) = (FakeImportService(limit: nil), Connection())
        service.answerText(.tunes(["Lost Girl"]))
        if isSent {
            service.hold(FakeImportService.text)
        } else {
            service.holdBeforeSend(FakeImportService.text)
        }
        let model = try await opened(service, connection: connection)
        await model.loadAllowance()
        model.photos.add([Self.photo]) { _ in }
        try await eventually { !model.photos.isPreparing }
        let untidyList = (1...5).map {
            "so the tune that we did in week \($0) was Sally Ann in A and also that other one from Bob, you know it"
        }.joined(separator: "\n")
        model.choose(.paste)
        model.text = untidyList
        await model.pressContinue()
        #expect(model.page == .permission(.text))
        model.readyMainButton(after: model.mainButtonWait)
        await model.allowAI()
        try await eventually { service.askedPages.count == 1 && service.sentTexts.count == (isSent ? 1 : 0) }
        model.back()
        model.text = "Sally Ann"
        await model.pressContinue()
        #expect(model.page == .review)
        #expect(model.reviewedLists.isEmpty == false)
        model.playlist = Self.link
        model.declinedTexts = [DeclinedTextKey("Cluck Old Hen")]
        let sentTexts = service.sentTexts
        let textRead = try #require(model.textReads.values.first)

        connection.hasService = false
        if closesItself { model.closeIfAccountClosed() } else { model.sheetDidClose(platformCoversSheets: true) }
        service.release(FakeImportService.text)
        _ = await textRead.value

        #expect(model.page == .source)
        #expect(model.review == nil)
        #expect(model.text.isEmpty)
        #expect(model.playlist.isEmpty)
        #expect(model.photos.pages.isEmpty)
        #expect(model.declinedTexts.isEmpty)
        #expect(model.textAnswers.isEmpty)
        #expect(model.reviewedLists.isEmpty)
        #expect(model.hasSomethingToLose == false)
        #expect(service.sentTexts == sentTexts)
    }

    /// A covered sheet has disappeared already, so nothing tells that it is gone.
    @Test func aSheetChosenAfterTheAccountChangedIsNotRead() async throws {
        let connection = Connection()
        let model = try await onSheets(GooglePicker(), connection: connection)
        let readCount = Mutex(0)
        model.pickSheet = { _, signIn in
            _ = try await signIn(URL(filePath: "/"), "")
            try Task.checkCancellation()
            readCount.withLock { $0 += 1 }
            return nil
        }
        await model.chooseGoogleSheet { page, _ in
            connection.hasService = false
            return page
        }
        #expect(readCount.withLock { $0 } == 0)
        #expect(model.isReading == false)
        #expect(model.failure == nil)
    }

    private static let photo = ChosenPhoto(name: "Photo") {
        let context = CGContext(
            data: nil, width: 40, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        return try PageImage.make(from: context.makeImage()!)
    }

    private static let sheetFailures: [(Result<GoogleSheet?, any Error>, String)] = [
        (.failure(GoogleSheetsError.offline), ImportCopy.offline),
        (.failure(GoogleSheetsError.tooLarge), ImportCopy.sheetTooLarge),
        (.failure(GoogleSheetsError.refused), ImportCopy.sheetRefused),
        (.success(sheet(["Empty": []])), ImportCopy.noTunesInSheet), (.success(sheet([:])), ImportCopy.noTunesInSheet),
    ]

    @Test(arguments: 0..<5)
    func aSheetThatCannotBeReadSaysWhy(index: Int) async throws {
        let (answer, failure) = Self.sheetFailures[index]
        let picker = GooglePicker()
        picker.answer(answer)
        let model = try await onSheets(picker)
        await chooseSheet(in: model)
        #expect(model.failure == failure)
        #expect(model.page == .sheets)
    }

    // MARK: Without a connection

    @Test(arguments: [ImportSource.playlistLink, .googleSheets])
    func tunesThatWereReadStayInReachWithoutAConnection(source: ImportSource) async throws {
        let (service, connection, picker) = (FakeImportService(), Connection(), GooglePicker())
        service.answerPlaylist([Self.part(["Sally Ann"])])
        picker.answer(.success(Self.sheet(["Fall": Self.tunesTab])))
        let model =
            source == .playlistLink
            ? try await reading(service, connection: connection) : try await onSheets(picker, connection: connection)
        if source == .googleSheets { await chooseSheet(in: model) }
        try await eventually { model.page == .review || model.page == .columns }
        model.back()
        model.back()
        #expect(model.page == .source)

        connection.isOffline = true
        #expect(model.canChoose(source))
        #expect(model.canChoose(source == .playlistLink ? .googleSheets : .playlistLink) == false)
        model.choose(source)
        await model.pressContinue()
        #expect(model.page == (source == .playlistLink ? .review : .columns))
    }

    @Test func thePartOfAPlaylistThatWasReadStaysInReachWithoutAConnection() async throws {
        let (service, connection) = (FakeImportService(), Connection())
        service.answerPlaylist([Self.part(["Sally Ann"], next: "a"), .failure(.offline)])
        let model = try await reading(service, connection: connection)
        try await eventually { model.playlistStopNote != nil }
        connection.isOffline = true
        model.back()
        model.back()
        // Another source takes the place of the page.
        model.choose(.paste)
        model.back()
        #expect(model.canChoose(.playlistLink))
        model.choose(.playlistLink)
        service.answerPlaylist([.failure(.offline)])
        await model.pressContinue()
        #expect(model.page == .reading)
        #expect(model.playlistRead?.tunes.map(\.title) == ["Sally Ann"])
    }

    @Test func anotherSheetAsksBeforeItReplacesAnEditedReview() async throws {
        let picker = GooglePicker()
        picker.answer(.success(Self.sheet(["Fall": Self.tunesTab])))
        let model = try await onSheets(picker)
        await chooseSheet(in: model)
        await model.pressContinue()
        model.review?.setTitle("Sally Ann Johnson", row: "row-0")
        model.back()
        model.back()
        model.readyMainButton(after: model.mainButtonWait)
        await chooseSheet(in: model)
        #expect(model.confirmsDiscard)
        #expect(model.page == .sheets)
        model.discard()
        #expect(model.page == .columns)
        #expect(model.review == nil)
    }

    @Test func aPressThatIsNotMeantForTheButtonOpensNoWindow() async throws {
        let picker = GooglePicker()
        let connection = Connection()
        let model = try await onSheets(picker, connection: connection)
        await chooseSheet(in: model, isStrayPress: true)
        model.holdMainButton()
        await chooseSheet(in: model)
        model.readyMainButton(after: model.mainButtonWait)
        connection.isOffline = true
        await chooseSheet(in: model)
        #expect(picker.pickCount == 0)
    }

    @Test(arguments: [nil, ""])
    func aBuildThatCannotSignInToGoogleOpensNoSheets(clientID: String?) async throws {
        let model = try await opened(googleClientID: clientID)
        #expect(model.canChoose(.googleSheets) == false)
        model.choose(.googleSheets)
        #expect(model.page == .source)
    }
}
