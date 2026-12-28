import CoreGraphics
import CrosstuneStore
import CrosstuneSync
import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneCommands
@testable import CrosstuneUI

/// How photos of a list, and a pasted list that the device cannot read, are read with AI.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct ImportPhotosTests {
    /// Five lines that the rules of the device read badly.
    private static let untidyList = """
        so the tunes we did last week were Sally Ann in A and also that other one from Bob, you know it
        then Cluck Old Hen which I always forget, and we should try it in D some time soon I think
        Angeline the Baker was the last one before the break and it went well, more of that please
        after the break it was mostly waltzes, I only remember that one of them was Tombigbee Waltz
        """

    private let root = TemporaryRoot()
    private let store: CrosstuneStore

    init() throws {
        store = try root.open()
    }

    // MARK: Setting up

    private func seed(photos: Bool? = nil, text: Bool? = nil) async throws {
        try await store.write { writer in
            try writer.put(
                UserSettings(
                    id: settingsID(clerkUserID: store.userID), createdAt: noon, audioQuality: "standard",
                    instruments: ["violin"], newTuneGenre: "Bluegrass", newTuneStatus: "learning"),
                at: noon)
        }
        if let photos { try await allow(.photos, photos) }
        if let text { try await allow(.text, text) }
    }

    private func allow(_ kind: AIReadKind, _ isAllowed: Bool) async throws {
        try await Commands(store: store).setAIAllowed(clerkUserID: store.userID, kind: kind, allowed: isAllowed)
    }

    private func answer(_ kind: AIReadKind) async throws -> Bool? {
        let id = settingsID(clerkUserID: store.userID)
        let row = try await store.read { db in try UserSettings.fetchOne(db, key: id) }
        return kind == .photos ? row?.aiPhotosAllowed : row?.aiTextAllowed
    }

    private final class Connection {
        var isOffline = false
    }

    private func opened(_ service: FakeImportService?, connection: Connection = Connection()) async -> ImportModel {
        let model = ImportModel(
            store: store, analytics: .noop, entry: .settings, isOffline: { connection.isOffline },
            importService: { service })
        await model.loadAllowance()
        return model
    }

    /// Photos of one gray each, so their data differs.
    private func photos(_ count: Int, from first: Int = 1) -> [ChosenPhoto] {
        (first..<first + count).map { number in
            ChosenPhoto(name: "Photo \(number)") { try PageImage.make(from: Self.image(gray: number)) }
        }
    }

    nonisolated private static func image(gray: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: 40, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(gray: Double(gray) / 40, alpha: 1)
        context.fill([CGRect(x: 0, y: 0, width: 40, height: 60)])
        return context.makeImage()!
    }

    /// A model on the page of the photos, with `count` of them ready to read.
    private func holding(
        _ count: Int, _ service: FakeImportService, connection: Connection = Connection()
    ) async throws -> ImportModel {
        let model = await opened(service, connection: connection)
        model.choose(.photos)
        try await eventually { model.page == .photos }
        try await add(photos(count), to: model)
        return model
    }

    private func add(_ photos: [ChosenPhoto], to model: ImportModel) async throws {
        model.addPhotos(photos)
        try await eventually { model.photos.isPreparing == false }
    }

    private func press(_ action: () async -> Void, in model: ImportModel) async {
        model.readyMainButton(after: model.mainButtonWait)
        await action()
    }

    private func retryPage(_ number: Int, in model: ImportModel) throws {
        model.retryPage(try #require(model.photos.pages.dropFirst(number - 1).first).id)
    }

    private func titles(_ model: ImportModel) -> [String]? { model.review?.rows.map(\.tune.title) }

    // MARK: Permission

    @Test(arguments: [nil, false])
    func thePersonAllowsPhotosBeforeAnyPickerShows(earlier: Bool?) async throws {
        let service = FakeImportService()
        try await seed(photos: earlier, text: true)
        let model = await opened(service)
        model.choose(.photos, with: .library)
        try await eventually { model.page == .permission(.photos) }
        #expect(model.requestedPicker == nil)

        model.declineAI()
        try await eventually { model.page == .source }
        #expect(model.requestedPicker == nil)
        #expect(try await answer(.photos) == earlier)

        model.choose(.photos, with: .library)
        try await eventually { model.page == .permission(.photos) }
        // A press meant for the page before does nothing.
        await model.allowAI()
        #expect(model.page == .permission(.photos))
        await press({ await model.allowAI() }, in: model)
        #expect(model.page == .photos)
        #expect(model.requestedPicker == .library)
        #expect(try await answer(.photos) == true)
        #expect(service.sentPages.isEmpty)
    }

    @Test func aStoredYesOpensThePickerAtOnce() async throws {
        try await seed(photos: true)
        let model = await opened(FakeImportService())
        model.choose(.photos, with: .camera)
        try await eventually { model.requestedPicker == .camera }
        #expect(model.page == .photos)
    }

    /// Free asks each time, since each text uses one of the few reads.
    @Test(
        arguments: [
            (limit: 3, stored: nil, asks: true), (limit: 3, stored: true, asks: true),
            (limit: nil, stored: nil, asks: true),
            (limit: nil, stored: false, asks: true), (limit: nil, stored: true, asks: false),
        ] as [(limit: Int?, stored: Bool?, asks: Bool)])
    func aTextIsSentOnlyOnceAllowed(limit: Int?, stored: Bool?, asks: Bool) async throws {
        let service = FakeImportService(limit: limit)
        // A yes to photos says nothing about text.
        try await seed(photos: true, text: stored)
        let model = await opened(service)
        model.choose(.paste)
        model.text = Self.untidyList
        await model.continueFromPaste()
        if asks {
            #expect(model.page == .permission(.text))
            #expect(service.sentTexts.isEmpty)
            await press({ await model.allowAI() }, in: model)
            #expect(try await answer(.text) == true)
        }
        try await eventually { model.page == .review }
        #expect(service.sentTexts == [Self.untidyList])
        #expect(titles(model) == ["Read with AI"])
    }

    @Test func notNowReadsTheTextOnTheDevice() async throws {
        let service = FakeImportService()
        try await seed()
        let model = await opened(service)
        model.choose(.paste)
        model.text = Self.untidyList
        await model.continueFromPaste()
        #expect(model.page == .permission(.text))

        model.declineAI()
        try await eventually { model.page == .review }
        #expect(service.sentTexts.isEmpty)
        #expect(try await answer(.text) == nil)
        #expect(titles(model)?.isEmpty == false)
        model.back()
        #expect(model.page == .paste)
    }

    enum NoTextRead: CaseIterable { case offline, noService, noReadsLeft, unknownAllowance, tooLong, readingIsOff }

    @Test(arguments: NoTextRead.allCases)
    func aTextThatCannotBeSentGoesToTheReviewWithNoQuestion(reason: NoTextRead) async throws {
        let service =
            switch reason {
            case .noReadsLeft: FakeImportService(used: 3, limit: 3)
            case .readingIsOff: FakeImportService(limit: 0)
            case .unknownAllowance: FakeImportService(isAllowanceKnown: false)
            case .offline, .noService, .tooLong: FakeImportService()
            }
        let connection = Connection()
        connection.isOffline = reason == .offline
        try await seed(text: true)
        let model = await opened(reason == .noService ? nil : service, connection: connection)
        model.choose(.paste)
        model.text = Self.untidyList
        if reason == .tooLong {
            model.text += String(repeating: "\nand one more tune that we played there once", count: 1200)
        }
        await model.continueFromPaste()

        #expect(model.page == .review)
        #expect(service.sentTexts.isEmpty)
    }

    @Test(
        arguments: [.tunes([]), .failure(.refused), .failure(.timedOut), .failure(.dailyLimit)]
            as [FakeImportService.Answer])
    func aTextWithNoAnswerIsReadOnTheDevice(answer: FakeImportService.Answer) async throws {
        let service = FakeImportService(limit: nil)
        service.answerText(answer)
        try await seed(text: true)
        let model = await opened(service)
        model.choose(.paste)
        model.text = Self.untidyList
        await model.continueFromPaste()

        try await eventually { model.page == .review }
        #expect(titles(model)?.isEmpty == false)
        #expect(service.sentTexts.count == 1)
    }

    @Test func leavingTheReadOfATextStopsItAndCountsItsUse() async throws {
        let service = FakeImportService(used: 1, limit: 3)
        service.hold(FakeImportService.text)
        try await seed()
        let model = await opened(service)
        model.choose(.paste)
        model.text = Self.untidyList
        await model.continueFromPaste()
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.sentTexts.count == 1 }
        #expect(model.page == .reading)

        model.back()
        #expect(model.page == .paste)
        try await eventually { model.reads.freeReadsLeft == 1 }
        #expect(model.review == nil)
    }

    /// The person can turn reading with AI off on another device while the app waits.
    @Test func theAnswerIsCheckedBeforeEverySend() async throws {
        let service = FakeImportService()
        service.hold(1, 2)
        try await seed(photos: true)
        let model = try await holding(4, service)
        await model.continueToNextPage()
        try await eventually { service.sentPages.count == 2 }

        try await allow(.photos, false)
        service.release(1, 2)
        // The pages that were sent finish, and the others wait for a new yes.
        try await eventually { model.page == .permission(.photos) }
        #expect(service.sentPages == [1, 2])
        #expect(model.photos.tunes.map(\.title) == ["Tune of page 1", "Tune of page 2"])

        await press({ await model.allowAI() }, in: model)
        try await eventually { model.page == .review }
        #expect(service.sentPages.sorted() == [1, 2, 3, 4])
        #expect(titles(model) == (1...4).map { "Tune of page \($0)" })
    }

    @Test func aSecondSendOfAPageChecksTheAnswerToo() async throws {
        let service = FakeImportService()
        service.answer(page: 1, .failure(.timedOut))
        try await seed(photos: true)
        let model = try await holding(2, service)
        await model.continueToNextPage()
        try await eventually { model.photos.isReading == false }
        #expect(model.page == .reading)

        try await allow(.photos, false)
        try retryPage(1, in: model)
        try await eventually { model.page == .permission(.photos) }
        #expect(service.sentPages.sorted() == [1, 2])

        // The tunes of the other page are not lost.
        model.declineAI()
        try await eventually { model.page == .review }
        #expect(titles(model) == ["Tune of page 2"])
    }

    // MARK: Reading

    @Test func pagesAreReadInOrderTwoAtATime() async throws {
        let service = FakeImportService()
        service.hold(1)
        try await seed(photos: true)
        let model = try await holding(5, service)
        await model.continueToNextPage()
        // The tunes of a page show while another is still read.
        try await eventually { model.photos.tunes.count == 4 }
        #expect(model.page == .reading)
        #expect(model.showsContinue == false)
        #expect(service.mostRunning == 2)
        #expect(service.sentPages == [1, 2, 3, 4, 5])

        service.release(1)
        try await eventually { model.page == .review }
        #expect(titles(model) == (1...5).map { "Tune of page \($0)" })
        #expect(model.review?.rows.map(\.tune.page) == [1, 2, 3, 4, 5])
        // The review came with no press, so a press on Return must not add.
        #expect(model.canAdd == false)
    }

    @Test func aPhotoAddedWhilePagesAreReadJoinsThem() async throws {
        let service = FakeImportService()
        service.hold(1, 2)
        try await seed(photos: true)
        let model = try await holding(2, service)
        await model.continueToNextPage()
        try await eventually { service.sentPages.count == 2 }

        try await add(photos(1, from: 3), to: model)
        #expect(model.page == .reading)
        #expect(model.photos.isReading)
        service.release(1, 2)
        try await eventually { model.page == .review }
        #expect(service.sentPages == [1, 2, 3])
        #expect(titles(model)?.count == 3)
    }

    @Test func aPageThatWasReadIsNeverSentAgain() async throws {
        let service = FakeImportService()
        service.answer(page: 2, .tunes([]))
        try await seed(photos: true)
        let model = try await holding(2, service)
        await model.continueToNextPage()
        try await eventually { model.photos.isReading == false }
        // A page without tunes keeps the person here, to see it.
        #expect(model.page == .reading)
        await model.continueToNextPage()
        #expect(titles(model) == ["Tune of page 1"])

        model.back()
        #expect(model.page == .photos)
        try await add(photos(1, from: 3), to: model)
        await model.continueToNextPage()
        try await eventually { model.photos.isReading == false && model.page == .reading }
        await model.continueToNextPage()
        #expect(titles(model) == ["Tune of page 1", "Tune of page 3"])
        #expect(service.sentPages == [1, 2, 3])
    }

    @Test func tryAgainSendsOnlyThePageThatFailed() async throws {
        let service = FakeImportService()
        service.answer(page: 2, .failure(.refused))
        try await seed(photos: true)
        let model = try await holding(3, service)
        await model.continueToNextPage()
        try await eventually { model.photos.isReading == false }
        #expect(model.page == .reading)
        #expect(model.showsContinue)

        service.answer(page: 2, .tunes(["Found at last"]))
        try retryPage(2, in: model)
        try await eventually { model.page == .review }
        #expect(titles(model) == ["Tune of page 1", "Found at last", "Tune of page 3"])
        #expect(service.sentPages == [1, 2, 3, 2])
    }

    @Test func theTunesReadBeforeALimitReachTheReview() async throws {
        let service = FakeImportService(limit: 5)
        try await seed(photos: true)
        let model = try await holding(5, service)
        // Another device used two of the reads after this one asked how many are left.
        service.use(2)
        await model.continueToNextPage()
        try await eventually { model.photos.isReading == false }

        #expect(model.page == .reading)
        #expect(model.reads.limitOnPhotos == .freeLimit)
        await model.continueToNextPage()
        #expect(model.page == .review)
        #expect(titles(model) == ["Tune of page 1", "Tune of page 2", "Tune of page 3"])
        #expect(model.photos.pages.map(\.isRead) == [true, true, true, false, false])
    }

    @Test(arguments: [.dailyLimit, .monthlyLimit, .notConfigured, .offline] as [ImportFailure])
    func aLimitStopsThePagesThatWait(limit: ImportFailure) async throws {
        let service = FakeImportService()
        for page in 1...6 { service.answer(page: page, .failure(limit)) }
        try await seed(photos: true)
        let model = try await holding(6, service)
        await model.continueToNextPage()
        try await eventually { model.photos.isReading == false }

        #expect(service.sentPages.count <= 2)
        #expect(model.photos.pages.allSatisfy { $0.isWaiting })
        #expect(model.page == .reading)
        #expect(model.showsContinue == false)
    }

    enum WayToLeave: CaseIterable { case whileItReads, afterItStoppedEarly }

    @Test(arguments: WayToLeave.allCases)
    func theFreeReadsLeftAreRightAfterBack(way: WayToLeave) async throws {
        let service = FakeImportService(limit: 10)
        if way == .whileItReads { service.hold(2) } else { service.answer(page: 3, .failure(.dailyLimit)) }
        try await seed(photos: true)
        let model = try await holding(4, service)
        #expect(model.reads.freeReadsLeft == 10)
        await model.continueToNextPage()
        switch way {
        case .whileItReads: try await eventually { service.sentPages == [1, 2, 3, 4] }
        case .afterItStoppedEarly: try await eventually { model.photos.isReading == false }
        }

        model.back()
        #expect(model.page == .photos)
        let left = try await service.allowance()
        try await eventually { model.reads.freeReadsLeft == 10 - left.used }
        #expect(left.used >= 2)
    }

    @Test func leavingStopsTheReadAndKeepsWhatWasRead() async throws {
        let service = FakeImportService()
        service.hold(2, 3)
        try await seed(photos: true)
        let model = try await holding(4, service)
        await model.continueToNextPage()
        try await eventually { service.sentPages.count == 3 }

        model.back()
        #expect(model.photos.isReading == false)
        service.release(2, 3)
        #expect(
            try await poll(timeout: .milliseconds(200)) { service.sentPages.count > 3 || model.review != nil } == false)
        #expect(model.photos.pages.first?.isRead == true)
        #expect(model.photos.pages.last?.isWaiting == true)
    }

    // MARK: Choosing photos

    @Test func aPhotoThatCannotBeOpenedDoesNotStopTheOthers() async throws {
        try await seed(photos: true)
        let model = try await holding(0, FakeImportService())
        let broken = ChosenPhoto(name: "Photo 2") { throw PreparedScan.Error.undecodable }
        try await add(photos(1) + [broken] + photos(1, from: 3), to: model)

        #expect(model.photos.pages.count == 2)
        #expect(model.failure == ScanCopy.unreadable(["Photo 2"]))
        #expect(model.canContinue)
    }

    @Test(arguments: [(limit: 2, held: 2), (limit: nil, held: 20)] as [(limit: Int?, held: Int)])
    func noMorePhotosAreTakenThanCanBeRead(limit: Int?, held: Int) async throws {
        try await seed(photos: true)
        let model = try await holding(1, FakeImportService(limit: limit))
        try await add(photos(24, from: 2), to: model)
        #expect(model.photos.pages.count == held)
        #expect(model.roomForPhotos == 0)
        model.requestPicker(.library)
        #expect(model.requestedPicker == nil)
    }

    @Test func droppedPhotosWaitForTheAnswer() async throws {
        let file = root.url.appending(path: "page.jpg")
        try PageImage.make(from: Self.image(gray: 9)).jpeg.write(to: file)
        try await seed()
        let model = await opened(FakeImportService())
        model.openFiles([file])
        try await eventually { model.page == .permission(.photos) }
        #expect(model.photos.pages.isEmpty)

        await press({ await model.allowAI() }, in: model)
        #expect(model.page == .photos)
        try await eventually { model.photos.isPreparing == false }
        #expect(model.photos.pages.count == 1)
        #expect(model.photos.pages.first?.image?.width == 40)
    }

    @Test func photosStayInReachWithoutAConnection() async throws {
        let connection = Connection()
        let service = FakeImportService()
        try await seed(photos: true)
        let model = try await holding(1, service, connection: connection)
        model.back()
        connection.isOffline = true
        #expect(model.canChoose(.photos))
        model.choose(.photos)
        try await eventually { model.page == .photos }
        await model.continueToNextPage()
        #expect(model.page == .photos)
        #expect(model.failure == ImportCopy.offline)
        #expect(service.sentPages.isEmpty)
    }

    // MARK: Losing work

    @Test func theSamePhotosOpenTheReviewWithItsEdits() async throws {
        let service = FakeImportService()
        try await seed(photos: true)
        let model = try await holding(1, service)
        await model.continueToNextPage()
        try await eventually { model.page == .review }
        let row = try #require(model.review?.rows.first?.key)
        model.review?.setTitle("Edited", row: row)
        model.back()
        await model.continueToNextPage()
        #expect(titles(model) == ["Edited"])

        model.back()
        try await add(photos(1, from: 2), to: model)
        await model.continueToNextPage()
        #expect(model.confirmsDiscard)
        #expect(service.sentPages == [1])
        model.discard()
        try await eventually { model.page == .review }
        #expect(titles(model) == ["Tune of page 1", "Tune of page 2"])
        #expect(service.sentPages == [1, 2])
    }

    @Test func aReadThatEndsWaitsForTheDiscardQuestion() async throws {
        let service = FakeImportService()
        service.hold(1)
        try await seed(photos: true)
        let model = try await holding(1, service)
        await model.continueToNextPage()
        model.requestClose()
        #expect(model.confirmsDiscard)
        service.release(1)
        try await eventually { model.photos.isReading == false }
        #expect(model.page == .reading)
        model.confirmsDiscard = false
        try await eventually { model.page == .review }
    }

    @Test(arguments: [false, true])
    func closingLetsThePhotosGo(whilePreparing: Bool) async throws {
        try await seed(photos: true)
        let model = try await holding(whilePreparing ? 0 : 2, FakeImportService())
        if whilePreparing { model.addPhotos(photos(3)) }
        model.requestClose()
        #expect(model.confirmsDiscard)
        #expect(model.photos.pages.isEmpty == false)
        model.discard()
        #expect(model.isClosed)
        model.sheetDidClose()
        #expect(model.photos.pages.isEmpty)
        #expect(try await poll(timeout: .milliseconds(200)) { !model.photos.pages.isEmpty } == false)
    }

    @Test func photosThatWereImportedAreGone() async throws {
        try await seed(photos: true)
        let model = try await holding(1, FakeImportService())
        await model.continueToNextPage()
        try await eventually { model.page == .review }
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(model.photos.pages.isEmpty)
        #expect(model.hasSomethingToLose == false)
    }

    @Test func getPremiumClosesTheImportAfterTheQuestion() async throws {
        try await seed(photos: true)
        let model = try await holding(1, FakeImportService())
        model.requestPremium()
        #expect(model.confirmsDiscard)
        #expect(model.opensPlanAfterClose == false)
        model.discard()
        #expect(model.isClosed)
        #expect(model.opensPlanAfterClose)
    }

    // MARK: The line on the photo

    /// The line itself with one line height over and under it, a little more to its left, and nothing
    /// outside the page.
    @Test(
        arguments: [
            (
                PagePosition(left: 0.2, top: 0.4, right: 0.7, bottom: 0.45),
                CGRect(x: 0.16, y: 0.35, width: 0.54, height: 0.15)
            ),
            (
                PagePosition(left: 0.01, top: 0.02, right: 0.99, bottom: 0.06),
                CGRect(x: 0, y: 0, width: 0.99, height: 0.1)
            ),
            (
                PagePosition(left: 0.5, top: 0.96, right: 1.2, bottom: 1.1),
                CGRect(x: 0.46, y: 0.92, width: 0.54, height: 0.08)
            ),
            (PagePosition(left: 1.1, top: 0.2, right: 1.4, bottom: 0.3), nil),
            (PagePosition(left: 0.1, top: -0.4, right: 0.4, bottom: -0.1), nil),
            (PagePosition(left: 0.4, top: 0.3, right: 0.2, bottom: 0.4), nil),
            (PagePosition(left: 0.4, top: 0.3, right: 0.6, bottom: 0.3), nil),
            (PagePosition(left: .nan, top: 0.3, right: 0.6, bottom: 0.4), nil),
        ] as [(PagePosition, CGRect?)])
    func theCropHoldsTheLineInsideThePage(position: PagePosition, area: CGRect?) throws {
        let crop = PageCrop.area(of: position)
        guard let area else {
            #expect(crop == nil)
            return
        }
        let found = try #require(crop)
        for (value, expected) in [
            (found.minX, area.minX), (found.minY, area.minY), (found.maxX, area.maxX), (found.maxY, area.maxY),
        ] {
            #expect(abs(value - expected) < 0.0001)
        }
    }
}
