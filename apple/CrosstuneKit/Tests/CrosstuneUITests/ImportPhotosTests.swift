import CoreGraphics
import CrosstuneStore
import CrosstuneSync
import CrosstuneTestSupport
import Foundation
import GRDB
import Synchronization
import Testing

@testable import CrosstuneCommands
@testable import CrosstuneUI

/// How photos of a list, and a pasted list that the device cannot read, are read with AI.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct ImportPhotosTests {
    /// Five lines that the rules of the device read badly.
    nonisolated private static let untidyList = """
        so the tunes we did last week were Sally Ann in A and also that other one from Bob, you know it
        then Cluck Old Hen which I always forget, and we should try it in D some time soon I think
        Angeline the Baker was the last one before the break and it went well, more of that please
        after the break it was mostly waltzes, I only remember that one of them was Tombigbee Waltz
        """
    /// Longer than the API takes. Each line is long too, as a list of short ones needs no AI.
    nonisolated private static let tooLongList =
        untidyList
        + (1...800).map {
            "\nand one more tune that we played there once and that nobody could name, which is number \($0)"
        }.joined()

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
        /// False once the session changed to another account.
        var hasService = true
    }

    private func opened(_ service: FakeImportService?, connection: Connection = Connection()) async -> ImportModel {
        let model = ImportModel(
            store: store, analytics: .noop, entry: .settings, isOffline: { connection.isOffline },
            importService: { connection.hasService ? service : nil })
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

    @Test(arguments: [nil, false], [PhotoPicker.library, .camera])
    func thePersonAllowsPhotosBeforeAnyPickerShows(earlier: Bool?, picker: PhotoPicker) async throws {
        let service = FakeImportService()
        try await seed(photos: earlier, text: true)
        let model = await opened(service)
        model.choose(.photos, with: picker)
        try await eventually { model.page == .permission(.photos) }
        #expect(model.requestedPicker == nil)

        model.declineAI()
        try await eventually { model.page == .source }
        #expect(model.requestedPicker == nil)
        #expect(try await answer(.photos) == earlier)

        model.choose(.photos, with: picker)
        try await eventually { model.page == .permission(.photos) }
        // A press meant for the page before does nothing.
        await model.allowAI()
        #expect(model.page == .permission(.photos))
        await press({ await model.allowAI() }, in: model)
        #expect(model.page == .photos)
        #expect(model.requestedPicker == picker)
        #expect(try await answer(.photos) == true)
        #expect(service.sentPages.isEmpty)
    }

    /// The person can add more photos long after they allowed the first ones.
    @Test func aPickerOnThePageOfThePhotosAsksOnceAIIsTurnedOff() async throws {
        try await seed(photos: true)
        let model = try await holding(1, FakeImportService())
        try await allow(.photos, false)
        model.requestPicker(.library)
        try await eventually { model.page == .permission(.photos) }
        #expect(model.requestedPicker == nil)

        model.declineAI()
        #expect(model.page == .photos)
        #expect(model.photos.pages.count == 1)

        model.requestPicker(.library)
        try await eventually { model.page == .permission(.photos) }
        await press({ await model.allowAI() }, in: model)
        #expect(model.page == .photos)
        #expect(model.requestedPicker == .library)
        model.back()
        #expect(model.page == .source)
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
        model.text = reason == .tooLong ? Self.tooLongList : Self.untidyList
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

    /// A model on the pasted text, after Back while AI reads it. The read stays out until its release.
    private func leftWhileReadingAText(_ service: FakeImportService) async throws -> ImportModel {
        service.hold(FakeImportService.text)
        try await seed()
        let model = await opened(service)
        model.choose(.paste)
        model.text = Self.untidyList
        await model.pressContinue()
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.sentTexts.count == 1 }
        #expect(model.page == .reading)
        model.back()
        #expect(model.page == .paste)
        // The read counts as soon as it is out.
        try await eventually { model.reads.freeReadsLeft == 2 }
        return model
    }

    /// The person paid for the answer, so the same text uses it, also when it holds no tunes.
    @Test(
        arguments: [.tunes(["Read with AI"]), .tunes([]), .failure(.refused), .failure(.unreadable)]
            as [FakeImportService.Answer], [false, true])
    func theSameTextIsSentOnce(answer: FakeImportService.Answer, continuesAtOnce: Bool) async throws {
        let service = FakeImportService(limit: 3)
        service.answerText(answer)
        let model = try await leftWhileReadingAText(service)
        // Nothing more is sent, so this changes nothing.
        try await allow(.text, false)
        if continuesAtOnce {
            await model.pressContinue()
            #expect(model.page == .reading)
            service.release(FakeImportService.text)
        } else {
            let loads = service.allowanceRequests
            service.release(FakeImportService.text)
            try await eventually { service.running == 0 && service.allowanceRequests > loads }
            #expect(model.page == .paste)
            await model.pressContinue()
        }

        try await eventually { model.page == .review }
        #expect(service.sentTexts.count == 1)
        if case .tunes(let found) = answer, !found.isEmpty {
            #expect(titles(model) == found)
        } else {
            #expect(titles(model)?.isEmpty == false)
        }
        #expect(model.reads.freeReadsLeft == 2)
    }

    @Test func changedTextIsANewRead() async throws {
        let service = FakeImportService(limit: 3)
        let model = try await leftWhileReadingAText(service)
        model.text += "\nand one more that I forgot the name of but it was in the key of G I think"
        service.answerText(.tunes(["Read later"]))
        await model.pressContinue()
        #expect(model.page == .permission(.text))
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.sentTexts.count == 2 }
        service.release(FakeImportService.text)
        try await eventually { model.page == .review }
        #expect(titles(model) == ["Read later"])

        // The first text still has its own answer.
        model.back()
        model.text = Self.untidyList
        await model.pressContinue()
        try await eventually { titles(model) == ["Read with AI"] }
        #expect(service.sentTexts.count == 2)
    }

    /// A read that the API gave back can be made again.
    @Test func aTextThatGotNoAnswerIsSentAgain() async throws {
        let service = FakeImportService(limit: 3)
        service.answerText(.failure(.timedOut))
        let model = try await leftWhileReadingAText(service)
        service.release(FakeImportService.text)
        try await eventually { model.reads.freeReadsLeft == 3 }

        service.answerText(.tunes(["Read with AI"]))
        await model.pressContinue()
        #expect(model.page == .permission(.text))
        await press({ await model.allowAI() }, in: model)
        try await eventually { model.page == .review }
        #expect(titles(model) == ["Read with AI"])
        #expect(service.sentTexts.count == 2)
    }

    @Test func aTextThatWaitsForABusyAPIStaysAfterBack() async throws {
        let service = FakeImportService()
        service.holdBeforeSend(FakeImportService.text)
        try await seed()
        let model = await opened(service)
        model.choose(.paste)
        model.text = Self.untidyList
        await model.pressContinue()
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.askedPages.count == 1 }
        model.back()
        service.release(FakeImportService.text)
        try await eventually { model.textReads.isEmpty }
        #expect(service.sentTexts.isEmpty)
        await model.pressContinue()
        #expect(model.page == .permission(.text))
    }

    /// A person can clear the field to paste the same list once more.
    @Test(arguments: [false, true])
    func aTextThatWasClearedIsNotPaidForAgain(isAnswered: Bool) async throws {
        let service = FakeImportService(limit: 3)
        let model = try await leftWhileReadingAText(service)
        if isAnswered {
            service.release(FakeImportService.text)
            try await eventually { model.textReads.isEmpty }
        }
        model.text = ""
        // The same list, as another app copies it.
        model.text = Self.untidyList.replacing("\n", with: " \r\n") + "\n\n"
        await model.pressContinue()
        #expect(isAskingAboutAI(model) == false)
        service.release(FakeImportService.text)
        try await eventually { titles(model) == ["Read with AI"] }
        #expect(service.sentTexts.count == 1)

        model.requestClose()
        model.discard()
        #expect(model.textAnswers.isEmpty)
    }

    // MARK: Text files

    /// The rules of the device find no tune in a heading, and read a long line badly.
    nonisolated private static let longHeading = "# " + String(repeating: "Sally Ann and Cluck Old Hen ", count: 4)

    private func open(_ text: String, asFileIn model: ImportModel) async throws {
        model.readFile = { _ in Data(text.utf8) }
        model.openFiles([root.url.appending(path: "tunes.txt")])
        try await eventually { model.page != .file || !model.isReading }
    }

    private func isAskingAboutAI(_ model: ImportModel) -> Bool {
        if case .permission = model.page { true } else { false }
    }

    @Test(arguments: [untidyList, longHeading])
    func anUntidyTextFileIsSentOnlyOnceAllowed(text: String) async throws {
        let service = FakeImportService(limit: 3)
        try await seed()
        let model = await opened(service)
        try await open(text, asFileIn: model)
        #expect(isAskingAboutAI(model))
        #expect(service.sentTexts.isEmpty)

        await press({ await model.allowAI() }, in: model)
        try await eventually { model.page == .review }
        #expect(service.sentTexts == [text])
        #expect(titles(model) == ["Read with AI"])

        // The answer is paid for, also when the file is opened once more.
        try await open(text, asFileIn: model)
        try await eventually { model.page == .review }
        #expect(service.sentTexts.count == 1)
    }

    @Test(arguments: [(untidyList, true), (longHeading, false)])
    func notNowReadsATextFileOnTheDevice(text: String, hasTunes: Bool) async throws {
        let service = FakeImportService()
        try await seed()
        let model = await opened(service)
        try await open(text, asFileIn: model)
        #expect(isAskingAboutAI(model))
        model.declineAI()
        try await eventually { !isAskingAboutAI(model) && !model.isReading }
        #expect(service.sentTexts.isEmpty)
        #expect(model.page == (hasTunes ? .review : .file))
        #expect(model.failure == (hasTunes ? nil : ImportCopy.noTunesInFile))
    }

    @Test func aTidyTextFileAsksNothing() async throws {
        let service = FakeImportService()
        try await seed()
        let model = await opened(service)
        try await open("Sally Ann\nCluck Old Hen", asFileIn: model)
        #expect(titles(model) == ["Sally Ann", "Cluck Old Hen"])
        #expect(service.sentTexts.isEmpty)
    }

    @Test func aTextFileIsNotSentOnceAIIsTurnedOffAfterAllow() async throws {
        let service = FakeImportService()
        service.holdBeforeSend(FakeImportService.text)
        try await seed()
        let model = await opened(service)
        try await open(Self.untidyList, asFileIn: model)
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.askedPages.count == 1 }
        try await allow(.text, false)
        service.release(FakeImportService.text)
        try await eventually { model.page == .review }
        #expect(service.sentTexts.isEmpty)
    }

    // MARK: A list that AI did not read

    /// Why AI gave no tunes for a list that the device likely read badly.
    enum UnreadList: CaseIterable {
        case dailyLimit, monthlyLimit, timedOut, unavailable, notConfigured, offline, noService, unknownAllowance
        case tooLong, foundNoTunes, refused, unreadable, notNow

        /// Whether no answer came, for a reason outside the person's control.
        var isTriedAgain: Bool {
            switch self {
            case .dailyLimit, .monthlyLimit, .timedOut, .unavailable, .notConfigured, .offline, .noService,
                .unknownAllowance:
                true
            case .tooLong, .foundNoTunes, .refused, .unreadable, .notNow: false
            }
        }

        /// Whether the list was sent and the API keeps the read.
        var usesRead: Bool { [.foundNoTunes, .refused, .unreadable].contains(self) }

        var answer: FakeImportService.Answer {
            switch self {
            case .dailyLimit: .failure(.dailyLimit)
            case .monthlyLimit: .failure(.monthlyLimit)
            case .timedOut: .failure(.timedOut)
            case .unavailable: .failure(.other)
            case .notConfigured: .failure(.notConfigured)
            case .refused: .failure(.refused)
            case .unreadable: .failure(.unreadable)
            case .foundNoTunes: .tunes([])
            case .offline, .noService, .unknownAllowance, .tooLong, .notNow: .tunes(["Read with AI"])
            }
        }
    }

    /// A model on the review of what the device found, after AI gave no tunes. AI can be reached again.
    private func reviewingUnreadList(_ reason: UnreadList, _ service: FakeImportService) async throws -> ImportModel {
        let connection = Connection()
        connection.isOffline = reason == .offline
        connection.hasService = reason != .noService
        service.answerText(reason.answer)
        try await seed()
        let model = await opened(service, connection: connection)
        model.choose(.paste)
        model.text = reason == .tooLong ? Self.tooLongList : Self.untidyList
        await model.pressContinue()
        if isAskingAboutAI(model) {
            if reason == .notNow { model.declineAI() } else { await press({ await model.allowAI() }, in: model) }
        }
        try await eventually { model.page == .review && model.reads.isLoading == false }
        #expect(model.hasTunesToAdd)
        connection.isOffline = false
        connection.hasService = true
        service.makeAllowanceKnown()
        service.answerText(.tunes(["Read with AI"]))
        return model
    }

    /// An answer that was paid for is kept, and so is the person's own choice.
    @Test(arguments: UnreadList.allCases)
    func continueOnTheSameTextTriesAIAgainWhenNoAnswerCame(reason: UnreadList) async throws {
        let service = FakeImportService(limit: 3, isAllowanceKnown: reason != .unknownAllowance)
        let model = try await reviewingUnreadList(reason, service)
        // The person's own choice needs no note.
        #expect(model.review?.lacksAIReading == (reason != .notNow))
        let (found, sentBefore) = (titles(model), service.sentTexts.count)
        #expect(try await service.allowance().used == (reason.usesRead ? 1 : 0))
        model.back()
        await model.pressContinue()

        #expect(isAskingAboutAI(model) == reason.isTriedAgain)
        #expect(service.sentTexts.count == sentBefore)
        if reason.isTriedAgain {
            await press({ await model.allowAI() }, in: model)
            try await eventually { model.page == .review }
            #expect(titles(model) == ["Read with AI"])
            #expect(model.review?.lacksAIReading == false)
        } else {
            #expect(model.page == .review)
            #expect(titles(model) == found)
            #expect(model.review?.lacksAIReading == (reason != .notNow))
        }
    }

    enum SettingOfAI: CaseIterable { case neverAsked, syncedNo, turnedOff, turnedOffAndAllowedSince }

    /// Turned off is a choice, so the review needs no note. It changes nothing about the question.
    @Test(arguments: SettingOfAI.allCases)
    func turnedOffDecidesTheNoteAndNothingElse(setting: SettingOfAI) async throws {
        let (service, connection) = (FakeImportService(limit: 3), Connection())
        try await seed()
        let userID = store.userID
        try await store.write { writer in
            switch setting {
            case .neverAsked: break
            // As it is stored when it comes from another device.
            case .syncedNo: try writer.setAIAllowed(clerkUserID: userID, kind: .text, allowed: false)
            case .turnedOff: try writer.setAIAllowed(clerkUserID: userID, allowed: false)
            case .turnedOffAndAllowedSince:
                try writer.setAIAllowed(clerkUserID: userID, allowed: false)
                try writer.setAIAllowed(clerkUserID: userID, allowed: true)
            }
        }
        let model = await opened(service, connection: connection)
        connection.isOffline = true
        model.choose(.paste)
        model.text = Self.untidyList
        await model.pressContinue()
        #expect(model.page == .review)
        #expect(model.review?.lacksAIReading == (setting != .turnedOff))

        connection.isOffline = false
        model.back()
        await model.pressContinue()
        #expect(isAskingAboutAI(model))
        #expect(service.sentTexts.isEmpty)
    }

    /// The note is about the tunes, so a review with none has no note either.
    @Test(arguments: [false, true])
    func aListWithNothingToCheckHasNoNote(isEmpty: Bool) async throws {
        try await seed()
        let connection = Connection()
        let model = await opened(FakeImportService(), connection: connection)
        connection.isOffline = true
        if isEmpty { model.readList = { _ in ListRead(tunes: [], lineCount: 4) } }
        model.choose(.paste)
        model.text = isEmpty ? Self.untidyList : "Sally Ann\nCluck Old Hen"
        await model.pressContinue()
        #expect((model.review?.untidyText != nil) == isEmpty)
        #expect(model.review?.lacksAIReading == false)
    }

    enum AnswerToDiscard: CaseIterable { case cancel, discard, notAsked }

    /// The question comes only when there is something to put in the place of the edits.
    @Test(arguments: AnswerToDiscard.allCases)
    func tryingAIAgainNeverReplacesEditsWithNoQuestion(answer: AnswerToDiscard) async throws {
        let service = FakeImportService(limit: 3)
        let connection = Connection()
        connection.isOffline = true
        try await seed()
        let model = await opened(service, connection: connection)
        model.choose(.paste)
        model.text = Self.untidyList
        await model.pressContinue()
        #expect(model.page == .review)
        model.review?.setTitle("Edited", row: try #require(model.review?.rows.first?.key))
        model.back()
        connection.isOffline = answer == .notAsked
        await model.pressContinue()
        #expect(model.confirmsDiscard == (answer != .notAsked))
        switch answer {
        case .discard:
            model.discard()
            #expect(isAskingAboutAI(model))
        case .cancel, .notAsked:
            model.confirmsDiscard = false
            try await eventually { model.page == .review }
            #expect(titles(model)?.first == "Edited")
        }
        #expect(service.sentTexts.isEmpty)
    }

    // MARK: A yes is for one send

    /// What becomes of a sent text while "Discard this import?" shows over an edited review.
    enum ReadBehindQuestion: CaseIterable { case fails, failsWithPremium, isAnswered, stillOut }

    /// On the free plan the yes was for the send that failed. With Premium the first yes holds.
    @Test(arguments: ReadBehindQuestion.allCases)
    func discardSendsNoTextByAnEarlierYes(outcome: ReadBehindQuestion) async throws {
        let isPremium = outcome == .failsWithPremium
        let service = FakeImportService(limit: isPremium ? nil : 3)
        service.hold(FakeImportService.text)
        if [.fails, .failsWithPremium].contains(outcome) { service.answerText(.failure(.timedOut)) }
        try await seed()
        let model = await opened(service)
        model.planDidChange(isPremium: isPremium)
        model.choose(.paste)
        model.text = Self.untidyList
        await model.pressContinue()
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.sentTexts.count == 1 }
        model.back()

        // Another list, whose review the person changes.
        model.text = "Sally Ann\nCluck Old Hen"
        await model.pressContinue()
        model.review?.setTitle("Edited", row: try #require(model.review?.rows.first?.key))
        model.back()
        model.text = Self.untidyList
        await model.pressContinue()
        #expect(model.confirmsDiscard)
        if outcome != .stillOut {
            service.release(FakeImportService.text)
            try await eventually { model.textReads.isEmpty }
        }
        service.answerText(.tunes(["Read with AI"]))
        model.discard()

        if outcome == .fails {
            #expect(isAskingAboutAI(model))
            #expect(service.sentTexts.count == 1)
            await press({ await model.allowAI() }, in: model)
        }
        service.release(FakeImportService.text)
        try await eventually { model.page == .review }
        #expect(titles(model) == ["Read with AI"])
        #expect(service.sentTexts.count == ([.fails, .failsWithPremium].contains(outcome) ? 2 : 1))
    }

    /// Premium can end while a question shows, and each read of the free plan asks.
    @Test func aYesOfPremiumSendsNothingOnTheFreePlan() async throws {
        let service = FakeImportService(limit: nil)
        try await seed(text: true)
        let model = await opened(service)
        model.planDidChange(isPremium: true)
        model.choose(.paste)
        model.text = "Sally Ann\nCluck Old Hen"
        await model.pressContinue()
        model.review?.setTitle("Edited", row: try #require(model.review?.rows.first?.key))
        model.back()
        model.text = Self.untidyList
        await model.pressContinue()
        #expect(model.confirmsDiscard)
        // The new numbers are not there yet.
        service.holdAllowance()
        model.planDidChange(isPremium: false)
        model.discard()
        #expect(isAskingAboutAI(model))
        #expect(service.sentTexts.isEmpty)
        service.releaseAllowance()
    }

    /// The first text waits for a busy API while the person allows another one.
    @Test func aYesForOneTextNeverSendsAnother() async throws {
        let service = FakeImportService(limit: 3)
        service.holdBeforeSend(FakeImportService.text)
        try await seed()
        let model = await opened(service)
        model.choose(.paste)
        model.text = Self.untidyList
        await model.pressContinue()
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.askedPages.count == 1 }
        model.back()
        let other = Self.untidyList + "\nand one more that I forgot the name of, but it was in the key of G"
        model.text = other
        await model.pressContinue()
        #expect(isAskingAboutAI(model))
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.askedPages.count == 2 }
        service.release(FakeImportService.text)
        try await eventually { model.page == .review && model.textReads.isEmpty }
        #expect(service.sentTexts == [other])
    }

    /// With Premium the first yes holds, but not for a list that the person did not want to send.
    @Test(arguments: [false, true])
    func aDeclinedTextAsksAgainBeforeItIsSent(isFile: Bool) async throws {
        let service = FakeImportService(limit: nil)
        try await seed()
        let model = await opened(service)
        func give(_ text: String) async throws {
            if isFile { return try await open(text, asFileIn: model) }
            if model.page == .review { model.back() } else { model.choose(.paste) }
            model.text = text
            await model.pressContinue()
        }
        try await give(Self.untidyList)
        try await eventually { isAskingAboutAI(model) }
        model.declineAI()
        try await eventually { model.page == .review }
        let other = Self.untidyList + "\nand one more that I forgot the name of, but it was in the key of G"
        try await give(other)
        try await eventually { isAskingAboutAI(model) }
        await press({ await model.allowAI() }, in: model)
        try await eventually { model.page == .review }

        // Neither the next import nor other white space makes it another list.
        await press({ try? await model.add() }, in: model)
        await press({ model.importAnotherList() }, in: model)
        #expect(model.page == .source)
        let sameList =
            "\n" + Self.untidyList.replacing(", ", with: ",").replacing(" ", with: "  ").replacing("\n", with: " \n\n")
        #expect(sameList.contains(/,\S/))
        service.answerText(.failure(.timedOut))
        try await give(sameList)
        try await eventually { isAskingAboutAI(model) || model.page == .review }
        #expect(isAskingAboutAI(model))
        #expect(service.sentTexts == [other])

        // The new yes holds, also when no answer came.
        await press({ await model.allowAI() }, in: model)
        try await eventually { model.page == .review }
        try await give(sameList)
        try await eventually { service.sentTexts == [other, sameList, sameList] }
    }

    /// Waits on the thread itself, so nothing else of the main actor runs meanwhile.
    private func stayOnThread(until isOver: () -> Bool) {
        while !isOver() { Thread.sleep(forTimeInterval: 0.001) }
    }

    /// Not Now is the later press, also when the yes is on its way to the store or just got there.
    @Test(arguments: [AIReadKind.photos, .text], [false, true])
    func notNowRightAfterAllowWins(kind: AIReadKind, isStored: Bool) async throws {
        let service = FakeImportService(limit: nil)
        try await seed()
        let isTurnedOff = kind == .photos
        if isTurnedOff {
            let userID = store.userID
            try await store.write { writer in try writer.setAIAllowed(clerkUserID: userID, allowed: false) }
        }
        let model = await opened(service)
        if kind == .photos {
            model.choose(.photos, with: .library)
        } else {
            model.choose(.paste)
            model.text = Self.untidyList
            await model.pressContinue()
        }
        try await eventually { isAskingAboutAI(model) }

        // Keeps the yes from the store until Not Now was pressed.
        let isWriting = Mutex(false)
        let canWrite = DispatchSemaphore(value: 0)
        let writer = Task.detached { [store] in
            try await store.write { _ in
                isWriting.withLock { $0 = true }
                if !isStored { canWrite.wait() }
            }
        }
        try await eventually { isWriting.withLock { $0 } }
        model.readyMainButton(after: model.mainButtonWait)
        let allowing = Task { await model.allowAI() }
        while !model.isReading { await Task.yield() }
        if isStored {
            let hasYes = Mutex(false)
            Task.detached { [store] in
                while await AIPermission.isGiven(for: kind, in: store) == false {}
                hasYes.withLock { $0 = true }
            }
            stayOnThread { hasYes.withLock { $0 } }
        }
        model.declineAI()
        canWrite.signal()
        try await writer.value
        await allowing.value

        try await eventually { model.page == (kind == .photos ? .source : .review) }
        #expect(model.requestedPicker == nil)
        #expect(service.askedPages.isEmpty)
        // Waits for every answer that is on its way to the store.
        #expect(await AIPermission.isGiven(for: kind, in: store) == false)
        #expect(try await answer(kind) == false)
        #expect(
            try await store.read { db in try MetaKey.aiReadingTurnedOff.value(in: db) ?? false } == isTurnedOff)
    }

    /// Keeps each write from the store until the semaphore gets a signal.
    private func holdWrites() async throws -> DispatchSemaphore {
        let isHeld = Mutex(false)
        let canWrite = DispatchSemaphore(value: 0)
        Task.detached { [store] in
            try await store.write { _ in
                isHeld.withLock { $0 = true }
                canWrite.wait()
            }
        }
        try await eventually { isHeld.withLock { $0 } }
        return canWrite
    }

    /// A model that asks about an untidy text.
    private func askingAboutText(_ service: FakeImportService) async throws -> ImportModel {
        let model = await opened(service)
        model.choose(.paste)
        model.text = Self.untidyList
        await model.pressContinue()
        #expect(isAskingAboutAI(model))
        return model
    }

    /// The task of an earlier press on Allow can start after Not Now.
    @Test(arguments: [AIReadKind.photos, .text])
    func anAllowThatStartsAfterNotNowDoesNothing(kind: AIReadKind) async throws {
        let service = FakeImportService(limit: nil)
        let model: ImportModel
        if kind == .photos {
            try await seed(photos: true)
            model = try await holding(1, service)
            await model.pressContinue()
            try await eventually { model.page == .review }
            model.back()
            try await add(photos(1, from: 2), to: model)
            try await allow(.photos, false)
            await model.pressContinue()
            model.sendWaitingPhotos()
            try await eventually { isAskingAboutAI(model) }
        } else {
            try await seed()
            model = try await askingAboutText(service)
        }
        let sentCount = service.askedPages.count

        model.readyMainButton(after: model.mainButtonWait)
        model.declineAI()
        await model.allowAI()
        #expect(model.canDeclineAI == false)
        try await eventually { model.page == .review }
        #expect(service.askedPages.count == sentCount)
        #expect(try await answer(kind) != true)
    }

    enum Press { case allow, notNow, turnOn, turnOff }

    /// Each press is made before the first of them is stored.
    @Test(
        arguments: [
            ([.allow, .notNow], false), ([.allow, .notNow, .allow], true), ([.allow, .turnOff], false),
            ([.turnOff, .allow], true), ([.allow, .turnOff, .notNow], false), ([.allow, .turnOn, .notNow], true),
            ([.allow, .notNow, .turnOn], true), ([.turnOn, .allow, .notNow], true),
        ] as [([Press], Bool)])
    func theLastAnswerAboutAIIsStored(presses: [Press], isAllowed: Bool) async throws {
        try await seed()
        let answers = AIAnswers.of(store)
        let canWrite = try await holdWrites()
        var yes: Task<AIAnswers.Yes, any Error>?
        for press in presses {
            switch press {
            case .allow: yes = answers.allow(.text, in: store)
            case .notNow: answers.takeBack(try #require(yes), in: store)
            case .turnOn: _ = answers.set(true, in: store)
            case .turnOff: _ = answers.set(false, in: store)
            }
        }
        canWrite.signal()
        #expect(await answers.isGiven(for: .text, in: store) == isAllowed)
    }

    /// The switch in Settings can be the later press, as an import can be open over it.
    @Test func turningAIOffInSettingsWinsOverAnEarlierAllow() async throws {
        let service = FakeImportService(limit: nil)
        try await seed()
        let model = try await askingAboutText(service)
        let settings = SettingsModel(store: store, engine: nil)
        try await eventually { settings.isLoaded }

        let canWrite = try await holdWrites()
        model.readyMainButton(after: model.mainButtonWait)
        let allowing = Task { await model.allowAI() }
        while !model.isReading { await Task.yield() }
        settings.setReadsListsWithAI(false)
        canWrite.signal()
        await allowing.value
        await settings.lastWrite?.value

        try await eventually { model.page == .review }
        #expect(try await answer(.text) == false)
        #expect(try await store.meta(.aiReadingTurnedOff, as: Bool.self) == true)
        #expect(service.sentTexts.isEmpty)
    }

    /// The yes is then still stored, and must send nothing.
    @Test func aNotNowThatCouldNotBeSavedIsSavedLater() async throws {
        let service = FakeImportService(limit: nil)
        try await seed()
        let otherStore = try root.open("user_b")
        try await Commands(store: otherStore).setAIAllowed(clerkUserID: "user_b", kind: .text, allowed: true)
        try await store.write { writer in
            try writer.db.execute(
                sql: """
                    CREATE TRIGGER refuse_no BEFORE UPDATE ON user_settings
                    WHEN NEW.ai_text_allowed = 0 BEGIN SELECT RAISE(ABORT, 'refused'); END
                    """)
        }
        let model = try await askingAboutText(service)
        model.readyMainButton(after: model.mainButtonWait)
        let allowing = Task { await model.allowAI() }
        while !model.isReading { await Task.yield() }
        model.declineAI()
        await allowing.value
        try await eventually { model.page == .review }
        #expect(try await answer(.text) == true)

        // Neither the stored yes nor a new one that cannot take its place sends anything.
        let next = try await askingAboutText(service)
        await press({ await next.allowAI() }, in: next)
        #expect(isAskingAboutAI(next))
        #expect(next.failure != nil)
        #expect(service.askedPages.isEmpty)

        try await store.write { writer in try writer.db.execute(sql: "DROP TRIGGER refuse_no") }
        ImportModel(
            store: otherStore, analytics: .noop, entry: .settings, isOffline: { false }, importService: { nil }
        ).didOpen()
        ImportModel(store: store, analytics: .noop, entry: .settings, isOffline: { false }, importService: { nil })
            .didOpen()
        try await eventually { try await answer(.text) == false }
        #expect(await AIPermission.isGiven(for: .text, in: otherStore))
    }

    /// A read that waits for a busy API was not sent yet, so Not Now stops it too.
    @Test func aDeclinedTextThatStillWaitsAsksAgain() async throws {
        let service = FakeImportService(limit: nil)
        service.holdBeforeSend(FakeImportService.text)
        try await seed()
        let model = await opened(service)
        model.choose(.paste)
        model.text = Self.untidyList
        await model.pressContinue()
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.askedPages == [FakeImportService.text] }
        model.back()
        // Other white space makes it another text to send, and the same one to decline.
        model.text = " " + Self.untidyList
        try await allow(.text, false)
        await model.pressContinue()
        #expect(isAskingAboutAI(model))
        model.declineAI()
        try await eventually { model.page == .review }
        try await allow(.text, true)

        model.back()
        model.text = Self.untidyList
        await model.pressContinue()
        #expect(isAskingAboutAI(model))
        service.release(FakeImportService.text)
        try await eventually { model.textReads.isEmpty }
        #expect(service.sentTexts.isEmpty)
    }

    // MARK: Premium during the import

    /// A model with no free reads left, on the review of what the device found in a list.
    private func outOfFreeReads(_ service: FakeImportService) async throws -> ImportModel {
        try await seed()
        let model = await opened(service)
        model.planDidChange(isPremium: false)
        #expect(model.canChoose(.photos) == false)
        model.choose(.paste)
        model.text = Self.untidyList
        await model.pressContinue()
        #expect(model.page == .review)
        return model
    }

    @Test func premiumEndsTheFreeLimitOfAnOpenImport() async throws {
        let service = FakeImportService(used: 3, limit: 3)
        let model = try await outOfFreeReads(service)
        service.setLimit(nil)
        model.planDidChange(isPremium: true)
        try await eventually { model.canChoose(.photos) }
        model.back()
        await model.pressContinue()
        #expect(isAskingAboutAI(model))
    }

    /// The API can learn of the new plan after the app.
    @Test(arguments: [false, true])
    func theReadsLeftAreAskedForOnceMoreAfterANewPlan(knowsPlanAtSecondAsk: Bool) async throws {
        let service = FakeImportService(used: 3, limit: 3)
        let model = try await outOfFreeReads(service)
        let requests = service.allowanceRequests
        model.planDidChange(isPremium: true)
        try await eventually { service.allowanceRequests == requests + 1 && !model.reads.isLoading }
        #expect(model.canChoose(.photos) == false)

        if knowsPlanAtSecondAsk { service.setLimit(nil) }
        // Nothing asks before the person uses the import.
        #expect(service.allowanceRequests == requests + 1)
        model.back()
        await model.pressContinue()
        #expect(isAskingAboutAI(model) == knowsPlanAtSecondAsk)
        #expect(service.allowanceRequests == requests + 2)
        model.back()
        await model.pressContinue()
        #expect(service.allowanceRequests == requests + 2)
    }

    @Test func anImportOpenedRightAfterThePurchaseAsksOnceMore() async throws {
        let service = FakeImportService(used: 3, limit: 3)
        try await seed()
        let model = await opened(service)
        model.planDidChange(isPremium: true)
        #expect(service.allowanceRequests == 1)
        service.setLimit(nil)
        model.choose(.paste)
        try await eventually { model.canChoose(.photos) }
        #expect(service.allowanceRequests == 2)
    }

    /// Nothing says when such a limit is over, and the API refuses the next text at no cost.
    @Test(arguments: [UnreadList.dailyLimit, .notConfigured])
    func aLimitThatATextMeetsStopsThatTextOnly(limit: UnreadList) async throws {
        let service = FakeImportService(limit: 3)
        let model = try await reviewingUnreadList(limit, service)
        #expect(model.canChoose(.photos))
        try await open(Self.longHeading, asFileIn: model)
        #expect(isAskingAboutAI(model))
    }

    @Test(
        arguments: [
            ("A\r\nB", true), ("A\rB", true), ("A  \nB\t", true), ("\n \nA\nB\n\n", true), (" A\nB", false),
            ("A\n\nB", false), ("A B", false), ("a\nB", false),
        ])
    func textsWithTheSameLinesShareAnAnswer(text: String, isSame: Bool) {
        #expect((TextKey(text) == TextKey("A\nB")) == isSame)
    }

    /// Back from a file leads to its page, where nothing else shows what was paid for.
    @Test(arguments: [false, true])
    func aFileThatAIReadIsSomethingToLose(isAnswered: Bool) async throws {
        let service = FakeImportService(limit: 3)
        service.hold(FakeImportService.text)
        try await seed()
        let model = await opened(service)
        try await open(Self.untidyList, asFileIn: model)
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.sentTexts.count == 1 }
        model.back()
        #expect(model.page == .file)
        if isAnswered {
            service.release(FakeImportService.text)
            try await eventually { model.textReads.isEmpty }
        }
        model.requestClose()
        #expect(model.confirmsDiscard)
        model.confirmsDiscard = false

        service.release(FakeImportService.text)
        try await open(Self.untidyList, asFileIn: model)
        try await eventually { model.page == .review }
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(model.hasSomethingToLose == false)
        #expect(service.sentTexts.count == 1)
    }

    @Test func closingCancelsTheReadOfAText() async throws {
        let service = FakeImportService(limit: 3)
        let model = try await leftWhileReadingAText(service)
        model.requestClose()
        model.discard()
        #expect(model.isClosed)
        try await eventually { service.running == 0 }
    }

    /// The person can turn reading with AI off on another device while the app waits. A new yes is for the
    /// photos that wait, and not for one that was refused, which would use one more read.
    @Test(arguments: [false, true])
    func theAnswerIsCheckedBeforeEverySend(isFirstRefused: Bool) async throws {
        let service = FakeImportService()
        service.hold(1, 2)
        if isFirstRefused { service.answer(page: 1, .failure(.refused)) }
        try await seed(photos: true)
        let model = try await holding(4, service)
        await model.pressContinue()
        try await eventually { service.sentPages.count == 2 }

        try await allow(.photos, false)
        service.release(1, 2)
        // The pages that were sent finish, and their tunes stay in reach.
        try await eventually { model.photos.isReading == false && model.reads.isLoading == false }
        #expect(model.page == .reading)
        #expect(service.sentPages == [1, 2])
        #expect(model.photos.tunes.map(\.page) == (isFirstRefused ? [2] : [1, 2]))
        #expect(model.isReadyToContinue)

        // The others wait for a new yes.
        model.sendWaitingPhotos()
        try await eventually { model.page == .permission(.photos) }
        #expect(service.sentPages == [1, 2])
        await press({ await model.allowAI() }, in: model)
        try await eventually { model.photos.pages.suffix(2).allSatisfy(\.isRead) && model.photos.isReading == false }
        #expect(service.sentPages.sorted() == [1, 2, 3, 4])
        #expect(model.photos.pages.first?.hasFailed == isFirstRefused)
        if !isFirstRefused {
            try await eventually { model.page == .review }
            #expect(titles(model) == (1...4).map { "Tune of page \($0)" })
        }
    }

    @Test func aSecondSendOfAPageChecksTheAnswerToo() async throws {
        let service = FakeImportService()
        service.answer(page: 1, .failure(.timedOut))
        try await seed(photos: true)
        let model = try await holding(2, service)
        await model.pressContinue()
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

    /// Where a photo is when the person turns reading with AI off.
    enum PhotoToSend: CaseIterable { case chosen, dropped, addedWhilePagesAreRead, waitingForABusyAPI }

    @Test(arguments: PhotoToSend.allCases)
    func aPhotoIsNotSentOnceAIIsTurnedOff(photo: PhotoToSend) async throws {
        let service = FakeImportService()
        try await seed(photos: true)
        let model = try await holding(1, service)
        switch photo {
        case .chosen, .dropped:
            if photo == .dropped {
                model.openFiles([try photoFile("page.jpg")])
                try await eventually { model.photos.isPreparing == false }
                #expect(model.photos.pages.count == 2)
            }
            try await allow(.photos, false)
            await model.pressContinue()
        case .addedWhilePagesAreRead:
            service.hold(1)
            await model.pressContinue()
            try await eventually { service.sentPages == [1] }
            try await allow(.photos, false)
            try await add(photos(1, from: 2), to: model)
            service.release(1)
        case .waitingForABusyAPI:
            service.holdBeforeSend(1)
            await model.pressContinue()
            try await eventually { service.askedPages == [1] }
            try await allow(.photos, false)
            service.release(1)
        }

        if photo == .addedWhilePagesAreRead {
            // The question never takes the place of tunes that just came.
            try await eventually { model.photos.isReading == false && model.reads.isLoading == false }
            #expect(model.page == .reading)
            #expect(service.sentPages == [1])
        } else {
            try await eventually { model.page == .permission(.photos) }
            #expect(service.sentPages.isEmpty)
        }
        #expect(model.photos.pages.last?.isWaiting == true)
    }

    @Test func aTextIsNotSentOnceAIIsTurnedOffAfterAllow() async throws {
        let service = FakeImportService()
        service.holdBeforeSend(FakeImportService.text)
        try await seed()
        let model = await opened(service)
        model.choose(.paste)
        model.text = Self.untidyList
        await model.continueFromPaste()
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.askedPages == [FakeImportService.text] }
        try await allow(.text, false)
        service.release(FakeImportService.text)

        try await eventually { model.page == .review }
        #expect(service.sentTexts.isEmpty)
        #expect(titles(model)?.isEmpty == false)
    }

    /// Return allows AI, and the same press or a second one must not send the photos that dropped in.
    @Test func aPressMeantForAllowSendsNoPhoto() async throws {
        let service = FakeImportService()
        try await seed()
        let model = await opened(service)
        model.openFiles([try photoFile("page.jpg")])
        try await eventually { model.page == .permission(.photos) }
        await press({ await model.allowAI() }, in: model)
        try await eventually { model.isReadyToContinue }

        await model.continueToNextPage()
        #expect(model.page == .photos)
        model.readyMainButton(after: model.mainButtonWait)
        await model.continueToNextPage(isStrayPress: true)
        #expect(model.page == .photos)
        #expect(service.askedPages.isEmpty)
        await model.continueToNextPage()
        try await eventually { model.page == .review }
    }

    // MARK: The answer of another device

    /// The syncs that the presses of an import ask for.
    @MainActor final class Syncs {
        /// `isHeld` waits until the test gives another end. `bringsTheNoBeforeAllow` pulls `serverRow` again,
        /// as the server does not have the newer yes yet.
        enum End { case keepsTheYes, bringsANo, bringsTheNoBeforeAllow, fails, isTooSlow, isOut, isHeld }

        var end = End.keepsTheYes
        /// The settings row that the server holds.
        var serverRow: JSONObject = [:]
        private(set) var count = 0
        private(set) var endedCount = 0

        /// Gives nil when the sync is still out, which then ends only once it is cancelled.
        func start() async -> End? {
            count += 1
            defer { endedCount += 1 }
            while end == .isHeld, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(2)) }
            return [.isTooSlow, .isOut].contains(end) ? nil : end
        }
    }

    /// Returns once the task is cancelled.
    nonisolated private static func waitForCancel() async throws { try await Task.sleep(for: .seconds(3600)) }

    private func opened(_ service: FakeImportService, _ syncs: Syncs) async throws -> ImportModel {
        try await seed(photos: true, text: true)
        let store = store
        let model = ImportModel(
            store: store, analytics: .noop, entry: .settings, isOffline: { false },
            syncAnswers: {
                guard let end = await syncs.start() else {
                    try? await Self.waitForCancel()
                    return false
                }
                if end == .bringsANo {
                    _ = try? await store.write { writer in
                        try writer.setAIAllowed(clerkUserID: store.userID, kind: .photos, allowed: false)
                        try writer.setAIAllowed(clerkUserID: store.userID, kind: .text, allowed: false)
                    }
                }
                if end == .bringsTheNoBeforeAllow {
                    let row = await syncs.serverRow
                    _ = try? await store.write { writer in
                        try writer.applyPullPage(rows: [(.userSettings, row)], nextSince: 1)
                    }
                }
                return end != .fails
            }, importService: { service })
        model.sleep = { _ in
            if await syncs.end != .isTooSlow { try await Self.waitForCancel() }
        }
        await model.loadAllowance()
        return model
    }

    /// Stores a no that the server holds, as a sync before the press does.
    private func pullANo(_ syncs: Syncs) async throws {
        let row: JSONObject = [
            "id": .string(settingsID(clerkUserID: store.userID)), "created_at": .string(noon.iso),
            "updated_at": .string(Timestamp.now.iso), "server_seq": .integer(1), "instruments": .array([]),
            "ai_photos_allowed": .bool(false), "ai_text_allowed": .bool(false),
        ]
        syncs.serverRow = row
        try await store.write { writer in try writer.applyPullPage(rows: [(.userSettings, row)], nextSince: 1) }
        #expect(try await answer(.photos) == false)
    }

    /// A press that starts a read when the person has allowed AI.
    enum ReadingPress: CaseIterable {
        case continueOnPhotos, continueOnText, textFile, retryPage, retryPhotos, drop

        var isText: Bool { self == .continueOnText || self == .textFile }
    }

    /// A model right before the press, and what makes the press.
    private func ready(
        for press: ReadingPress, _ service: FakeImportService, _ syncs: Syncs
    ) async throws -> (ImportModel, press: () async throws -> Void) {
        let model = try await opened(service, syncs)
        if press.isText {
            guard press == .continueOnText else {
                return (
                    model,
                    {
                        model.readFile = { _ in Data(Self.untidyList.utf8) }
                        model.openFiles([root.url.appending(path: "tunes.txt")])
                    }
                )
            }
            model.choose(.paste)
            model.text = Self.untidyList
            return (model, { Task { await model.pressContinue() } })
        }
        model.choose(.photos)
        try await eventually { model.page == .photos }
        try await add(photos(1), to: model)
        guard press != .continueOnPhotos else { return (model, { Task { await model.pressContinue() } }) }

        service.answer(page: 1, .failure(press == .retryPhotos ? .offline : .refused))
        await model.pressContinue()
        try await eventually { model.photos.isReading == false && model.reads.isLoading == false }
        #expect(model.page == .reading)
        service.answer(page: 1, .tunes(["Tune of page 1"]))
        return switch press {
        case .retryPage: (model, { try retryPage(1, in: model) })
        case .retryPhotos: (model, { model.retryPhotos() })
        default: (model, { model.openFiles([try photoFile("page.jpg")]) })
        }
    }

    /// A no that was given on another device is not stored here before a sync. Without one, a stored yes
    /// says too little.
    @Test(arguments: ReadingPress.allCases, [Syncs.End.keepsTheYes, .bringsANo, .fails, .isTooSlow])
    func aPressThatStartsAReadSyncsFirst(press: ReadingPress, end: Syncs.End) async throws {
        let (service, syncs) = (FakeImportService(limit: nil), Syncs())
        let (model, makePress) = try await ready(for: press, service, syncs)
        let (syncCount, sentCount) = (syncs.count, service.askedPages.count)
        syncs.end = end

        try await makePress()
        if end == .keepsTheYes {
            try await eventually { service.askedPages.count == sentCount + 1 && !model.photos.isReading }
            #expect(isAskingAboutAI(model) == false)
        } else {
            try await eventually { isAskingAboutAI(model) }
            #expect(service.sentPages.count + service.sentTexts.count == sentCount)
            // The answer is new, so nothing waits for a sync.
            syncs.end = .isOut
            await self.press({ await model.allowAI() }, in: model)
            try await eventually { service.sentPages.count + service.sentTexts.count == sentCount + 1 }
        }
        #expect(syncs.count == syncCount + 1)
    }

    /// Back can come while the answer of the first press is still awaited. The next press syncs itself.
    @Test(arguments: [ReadingPress.continueOnPhotos, .continueOnText, .textFile])
    func nothingIsSentAfterACancelDuringTheSync(press: ReadingPress) async throws {
        let (service, syncs) = (FakeImportService(limit: nil), Syncs())
        let (model, makePress) = try await ready(for: press, service, syncs)
        syncs.end = .isOut
        try await makePress()
        try await eventually { syncs.count == 1 }
        #expect(isAskingAboutAI(model) == false)
        // The page says that the list is read.
        #expect(press == .continueOnPhotos ? model.page == .reading && model.photos.isReading : model.isReading)

        model.back()
        syncs.end = .keepsTheYes
        if press == .continueOnText { model.choose(.paste) }
        try await makePress()
        try await eventually { model.page == .review }
        #expect(syncs.count == 2)
        #expect(service.sentPages.count + service.sentTexts.count == 1)
    }

    /// What would go out while "Discard this import?" shows.
    enum SendBehindQuestion: CaseIterable { case firstPhoto, laterPhoto, waitingText }

    /// Cancel in the question goes on with the read, also when everything was ready before the answer.
    @Test(arguments: SendBehindQuestion.allCases, [false, true])
    func nothingIsSentBehindTheDiscardQuestion(send: SendBehindQuestion, isKept: Bool) async throws {
        let (service, syncs) = (FakeImportService(limit: nil), Syncs())
        let (model, makePress) = try await ready(
            for: send == .waitingText ? .continueOnText : .continueOnPhotos, service, syncs)
        let sentCount = send == .laterPhoto ? 2 : 0
        switch send {
        case .firstPhoto: syncs.end = .isHeld
        case .laterPhoto:
            try await add(photos(2, from: 2), to: model)
            service.hold(1, 2)
        case .waitingText: service.tellToWait(FakeImportService.text)
        }
        try await makePress()
        switch send {
        case .firstPhoto: try await eventually { syncs.count == 1 }
        case .laterPhoto: try await eventually { service.sentPages.count == 2 }
        case .waitingText: try await eventually { service.waitingPages.count == 1 }
        }

        model.requestClose()
        #expect(model.confirmsDiscard)
        syncs.end = .keepsTheYes
        service.release(1, 2)
        service.release(FakeImportService.text)
        // Time for a wrong send. A right one waits as long as the question shows.
        try await Task.sleep(for: .milliseconds(50))
        #expect(service.sentPages.count + service.sentTexts.count == sentCount)

        if isKept {
            model.confirmsDiscard = false
            try await eventually { service.sentPages.count + service.sentTexts.count == sentCount + 1 }
        } else {
            model.discard()
            #expect(model.isClosed)
            try await eventually { model.photos.isReading == false && model.textReads.isEmpty }
            #expect(service.sentPages.count + service.sentTexts.count == sentCount)
        }
    }

    /// The sync that Discard cancels still says that it is done, and the yes is stored here.
    @Test(arguments: [ReadingPress.continueOnPhotos, .continueOnText])
    func nothingIsSentAfterADiscardDuringTheSync(press: ReadingPress) async throws {
        let (service, syncs) = (FakeImportService(limit: nil), Syncs())
        let (model, makePress) = try await ready(for: press, service, syncs)
        syncs.end = .isHeld
        try await makePress()
        try await eventually { syncs.count == 1 }

        model.requestClose()
        #expect(model.confirmsDiscard)
        model.discard()
        #expect(model.isClosed)
        // Time for a wrong send.
        try await Task.sleep(for: .milliseconds(50))
        #expect(service.sentPages.count + service.sentTexts.count == 0)
        #expect(syncs.count == 1)
    }

    /// The question about edits can stay open for long, so only the press on Discard starts the read.
    @Test(arguments: [Syncs.End.keepsTheYes, .bringsANo, .fails])
    func aReadThatReplacesEditsSyncsAfterDiscard(end: Syncs.End) async throws {
        let (service, syncs) = (FakeImportService(limit: nil), Syncs())
        let model = try await opened(service, syncs)
        model.choose(.paste)
        model.text = "Sally Ann\nCluck Old Hen"
        await model.pressContinue()
        model.review?.setTitle("Edited", row: try #require(model.review?.rows.first?.key))
        model.back()
        model.text = Self.untidyList
        await model.pressContinue()
        #expect(model.confirmsDiscard)
        #expect(syncs.count == 0)

        syncs.end = end
        model.discard()
        if end == .keepsTheYes {
            try await eventually { titles(model) == ["Read with AI"] }
        } else {
            try await eventually { isAskingAboutAI(model) }
        }
        #expect(syncs.count == 1)
        #expect(service.sentTexts.count == (end == .keepsTheYes ? 1 : 0))
    }

    /// The API told the text to wait, and the person comes back to it. Only their newest press counts
    /// for the next try.
    @Test(arguments: [Syncs.End.keepsTheYes, .bringsANo, .fails])
    func theNewestPressDecidesForATextThatWaits(end: Syncs.End) async throws {
        let (service, syncs) = (FakeImportService(limit: nil), Syncs())
        service.tellToWait(FakeImportService.text)
        let (model, makePress) = try await ready(for: .continueOnText, service, syncs)
        try await makePress()
        try await eventually { service.waitingPages.count == 1 }
        model.back()
        syncs.end = end
        try await makePress()
        try await eventually { model.page == .reading }
        service.release(FakeImportService.text)

        if end == .keepsTheYes {
            try await eventually { titles(model) == ["Read with AI"] }
        } else {
            try await eventually { isAskingAboutAI(model) }
            #expect(service.sentTexts.isEmpty)
            await press({ await model.allowAI() }, in: model)
            try await eventually { titles(model) == ["Read with AI"] }
        }
        #expect(service.sentTexts.count == 1)
        #expect(syncs.count == 2)
    }

    /// The next try belongs to the same press, and still asks for the answer that is stored here.
    @Test(arguments: [ReadingPress.continueOnPhotos, .continueOnText], [false, true])
    func aRepeatAfterABusyAPIStartsNoSync(press: ReadingPress, isTurnedOff: Bool) async throws {
        let (service, syncs) = (FakeImportService(limit: nil), Syncs())
        let page = press.isText ? FakeImportService.text : 1
        service.tellToWait(page)
        let (model, makePress) = try await ready(for: press, service, syncs)
        try await makePress()
        try await eventually { service.waitingPages == [page] }
        if isTurnedOff { try await allow(press.isText ? .text : .photos, false) }
        service.release(page)
        try await eventually { model.page != .reading }
        #expect(service.sentPages.count + service.sentTexts.count == (isTurnedOff ? 0 : 1))
        #expect(syncs.count == 1)
    }

    @Test func aCancelledCheckStartsNoSync() async throws {
        try await seed(photos: true)
        let syncs = Syncs()
        let check = AnswerCheck(.photos, in: store, sync: { await syncs.start() != nil })
        check.cancel()
        #expect(await check.isAllowed() == false)
        #expect(syncs.count == 0)
    }

    /// A photo that is added while the first one waits for its sync is a press of its own.
    @Test func aNewerPressEndsTheSyncOfTheOneBefore() async throws {
        let (service, syncs) = (FakeImportService(limit: nil), Syncs())
        let (model, makePress) = try await ready(for: .continueOnPhotos, service, syncs)
        syncs.end = .isOut
        try await makePress()
        try await eventually { syncs.count == 1 }
        syncs.end = .keepsTheYes
        try await add(photos(1, from: 2), to: model)
        try await eventually { service.sentPages == [1, 2] }
        #expect(syncs.count == 2)
    }

    /// With an older yes stored here and a sync that did not finish. Only the switch in Settings turns AI
    /// off, so the yes stays.
    @Test(arguments: [false, true])
    func photosThatThePersonDeclinedAskAgain(isPhotoAdded: Bool) async throws {
        let (service, syncs) = (FakeImportService(limit: nil), Syncs())
        let (model, makePress) = try await ready(for: .continueOnPhotos, service, syncs)
        syncs.end = .fails
        try await makePress()
        try await eventually { isAskingAboutAI(model) }
        model.declineAI()
        #expect(try await answer(.photos) == true)

        syncs.end = .keepsTheYes
        model.choose(.photos)
        try await eventually { model.page == .photos }
        if isPhotoAdded { try await add(photos(1, from: 2), to: model) }
        await model.pressContinue()
        try await eventually { isAskingAboutAI(model) }
        #expect(service.sentPages.isEmpty)
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.sentPages == (isPhotoAdded ? [1, 2] : [1]) }
    }

    /// The later photos are of the same press, and still ask for the answer that is stored here.
    @Test(arguments: [false, true])
    func theSyncRunsOnceForAllPhotosOfAPress(isTurnedOff: Bool) async throws {
        let (service, syncs) = (FakeImportService(limit: nil), Syncs())
        service.hold(1, 2)
        let (model, makePress) = try await ready(for: .continueOnPhotos, service, syncs)
        try await add(photos(2, from: 2), to: model)
        try await makePress()
        try await eventually { service.sentPages.count == 2 }
        if isTurnedOff { try await allow(.photos, false) }
        service.release(1, 2)
        try await eventually { model.photos.isReading == false }
        #expect(service.sentPages == (isTurnedOff ? [1, 2] : [1, 2, 3]))
        #expect(syncs.count == 1)
    }

    /// Try Again on a photo while others are still read is a press of its own.
    @Test func aRetryDuringAReadSyncsToo() async throws {
        let (service, syncs) = (FakeImportService(limit: nil), Syncs())
        service.hold(2)
        service.answer(page: 1, .failure(.refused))
        let (model, makePress) = try await ready(for: .continueOnPhotos, service, syncs)
        try await add(photos(1, from: 2), to: model)
        try await makePress()
        try await eventually { model.photos.pages.first?.hasFailed == true && service.sentPages == [1, 2] }
        syncs.end = .bringsANo
        try retryPage(1, in: model)
        try await eventually { model.photos.pages.first?.isWaiting == true }
        service.release(2)
        try await eventually { model.photos.isReading == false }
        #expect(syncs.count == 2)
        #expect(service.sentPages == [1, 2])
    }

    /// The question comes anyway, so the person does not wait for it.
    @Test(arguments: [false, true])
    func aPressThatAsksAnywayDoesNotSync(isText: Bool) async throws {
        let (service, syncs) = (FakeImportService(limit: 3), Syncs())
        let (model, makePress) = try await ready(for: isText ? .continueOnText : .continueOnPhotos, service, syncs)
        // The free plan asks before each text.
        if !isText { try await allow(.photos, false) }
        syncs.end = .isOut
        try await makePress()
        try await eventually { isAskingAboutAI(model) }
        #expect(syncs.count == 0)
    }

    // MARK: The reads left

    /// The first answer can take longer than a pasted text waits for it.
    @Test func anAllowanceThatComesLateIsStillUsed() async throws {
        let service = FakeImportService(used: 1, limit: 3)
        service.holdAllowance()
        let reads = AIReads()
        let opening = Task { await reads.load(from: service) }
        try await eventually { service.allowanceRequests == 1 }

        #expect(await reads.allowance(within: .milliseconds(20), from: service) == nil)
        async let waited = reads.allowance(within: .seconds(30), from: service)
        service.releaseAllowance()
        #expect(await waited?.used == 1)
        _ = await opening.value
        #expect(reads.freeReadsLeft == 2)
        #expect(service.allowanceRequests == 1)
    }

    /// The person can choose photos before the number of reads left is known.
    @Test func noMorePhotosAreNamedOrSentThanReadsAreLeft() async throws {
        let service = FakeImportService(limit: 2, isAllowanceKnown: false)
        try await seed(photos: true)
        let model = try await holding(3, service)
        service.makeAllowanceKnown()
        await model.loadAllowance()
        #expect(model.freeReadsToUse == 2)

        await model.pressContinue()
        try await eventually { model.photos.isReading == false }
        #expect(service.askedPages.sorted() == [1, 2])
        #expect(model.photos.stop == .failure(.freeLimit))
        #expect(model.photos.tunes.count == 2)
    }

    // MARK: Reading

    @Test func pagesAreReadInOrderTwoAtATime() async throws {
        let service = FakeImportService()
        service.hold(1)
        try await seed(photos: true)
        let model = try await holding(5, service)
        await model.pressContinue()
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
        await model.pressContinue()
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
        await model.pressContinue()
        try await eventually { model.photos.isReading == false }
        // A page without tunes keeps the person here, to see it.
        #expect(model.page == .reading)
        await model.pressContinue()
        #expect(titles(model) == ["Tune of page 1"])

        model.back()
        #expect(model.page == .photos)
        try await add(photos(1, from: 3), to: model)
        await model.pressContinue()
        try await eventually { model.photos.isReading == false && model.page == .reading }
        await model.pressContinue()
        #expect(titles(model) == ["Tune of page 1", "Tune of page 3"])
        #expect(service.sentPages == [1, 2, 3])
    }

    @Test(
        arguments: [
            (.failure(.noResponse(isTimeout: true)), ImportCopy.pageNoConnection),
            (.failure(.noResponse(isTimeout: false)), ImportCopy.pageNoConnection),
            (.failure(.timedOut), ImportCopy.pageFailed), (.failure(.unreadable), ImportCopy.pageFailed),
            (.failure(.other), ImportCopy.pageFailed), (.tunes([]), ImportCopy.noTunesOnPage),
        ] as [(FakeImportService.Answer, String)])
    func aPageSaysWhyItGaveNoTunes(answer: FakeImportService.Answer, problem: String) async throws {
        let service = FakeImportService()
        service.answer(page: 1, answer)
        try await seed(photos: true)
        let model = try await holding(1, service)
        await model.pressContinue()
        try await eventually { model.photos.isReading == false }
        #expect(model.photos.pages.map(\.problem) == [problem])
    }

    @Test func tryAgainSendsOnlyThePageThatFailed() async throws {
        let service = FakeImportService()
        service.answer(page: 2, .failure(.refused))
        try await seed(photos: true)
        let model = try await holding(3, service)
        await model.pressContinue()
        try await eventually { model.photos.isReading == false }
        #expect(model.page == .reading)
        #expect(model.showsContinue)

        // A page that joins now does not pay for the one that failed.
        try await add(photos(1, from: 4), to: model)
        try await eventually { model.photos.pages.last?.isRead == true && model.photos.isReading == false }
        #expect(service.sentPages == [1, 2, 3, 4])
        #expect(model.photos.pages.dropFirst().first?.hasFailed == true)

        service.answer(page: 2, .tunes(["Found at last"]))
        try retryPage(2, in: model)
        try await eventually { model.page == .review }
        #expect(titles(model) == ["Tune of page 1", "Found at last", "Tune of page 3", "Tune of page 4"])
        #expect(service.sentPages == [1, 2, 3, 4, 2])
    }

    /// Continue comes with the end of the read, under a press that was not meant for it.
    @Test func continueWaitsOnceThePagesAreRead() async throws {
        let service = FakeImportService()
        service.hold(1)
        service.answer(page: 2, .failure(.refused))
        try await seed(photos: true)
        let model = try await holding(2, service)
        await model.pressContinue()
        model.readyMainButton(after: model.mainButtonWait)
        service.release(1)
        try await eventually { model.showsContinue }
        await model.continueToNextPage()
        #expect(model.page == .reading)
    }

    @Test func photosAreSentAgainOnceTheConnectionIsBack() async throws {
        let service = FakeImportService()
        for page in 1...2 { service.answer(page: page, .failure(.offline)) }
        try await seed(photos: true)
        let model = try await holding(2, service)
        await model.pressContinue()
        try await eventually { model.photos.isReading == false }
        #expect(model.canRetryPhotos)

        for page in 1...2 { service.answer(page: page, .tunes(["Tune of page \(page)"])) }
        model.retryPhotos()
        try await eventually { model.page == .review }
        #expect(titles(model) == ["Tune of page 1", "Tune of page 2"])
    }

    /// The person can press Back and Continue before a page that was sent has its answer, and can
    /// pay for each send.
    @Test(arguments: [false, true])
    func aPageIsNotSentAgainWhileItsAnswerCanStillCome(isRefused: Bool) async throws {
        let service = FakeImportService()
        service.hold(1, 2)
        if isRefused { service.answer(page: 1, .failure(.refused)) }
        try await seed(photos: true)
        let model = try await holding(4, service)
        await model.pressContinue()
        try await eventually { service.sentPages.count == 2 }

        model.back()
        await model.pressContinue()
        #expect(model.page == .reading)
        #expect(model.photos.isReading)
        #expect(model.photos.pages.first?.isSending == true)
        // The pages that wait do not wait for every page of before.
        service.release(2)
        try await eventually { service.sentPages.sorted() == [1, 2, 3, 4] }
        #expect(service.running >= 1)

        service.release(1)
        try await eventually { model.photos.isReading == false }
        if isRefused {
            #expect(model.page == .reading)
            #expect(model.photos.pages.first?.hasFailed == true)
        } else {
            try await eventually { model.page == .review }
            #expect(titles(model) == (1...4).map { "Tune of page \($0)" })
        }
        #expect(service.sentPages.count == 4)
    }

    @Test(arguments: [false, true])
    func aPageThatWaitsForABusyAPIStaysAfterBack(continuesAtOnce: Bool) async throws {
        let service = FakeImportService()
        service.holdBeforeSend(1)
        try await seed(photos: true)
        let model = try await holding(1, service)
        await model.pressContinue()
        try await eventually { service.askedPages == [1] }

        model.back()
        if !continuesAtOnce {
            service.release(1)
            try await eventually { model.photos.isReading == false }
            #expect(service.sentPages.isEmpty)
            #expect(model.photos.pages.first?.isWaiting == true)
        }
        await model.pressContinue()
        #expect(model.page == .reading)
        service.release(1)
        try await eventually { model.page == .review }
        #expect(service.sentPages == [1])
    }

    /// The API counts a read as soon as it is sent.
    @Test func continueLeadsToTheLastFreeReadThatIsOut() async throws {
        let service = FakeImportService(limit: 1)
        service.hold(1)
        try await seed(photos: true)
        let model = try await holding(1, service)
        await model.pressContinue()
        try await eventually { service.sentPages == [1] }
        model.back()
        try await eventually { model.reads.freeReadsLeft == 0 }

        await model.pressContinue()
        #expect(model.page == .reading)
        service.release(1)
        try await eventually { model.page == .review }
        #expect(service.sentPages == [1])
    }

    /// Why the number of reads left can still change.
    enum OldNumber: CaseIterable { case aPageIsOut, aNewNumberIsOnItsWay, aTextIsOut }

    /// The number of before still holds the read that was given back.
    @Test(arguments: OldNumber.allCases)
    func aReadThatWasGivenBackIsUsedAgain(reason: OldNumber) async throws {
        let count = reason == .aPageIsOut ? 3 : 1
        let service = FakeImportService(limit: count)
        service.hold(1, 2, FakeImportService.text)
        service.answer(page: 1, .failure(.timedOut))
        service.answerText(.failure(.timedOut))
        try await seed(photos: true)
        let model = try await holding(count, service)
        if reason == .aTextIsOut {
            model.back()
            model.choose(.paste)
            model.text = Self.untidyList
            await model.pressContinue()
            await press({ await model.allowAI() }, in: model)
            try await eventually { service.sentTexts.count == 1 }
            model.back()
            model.back()
            try await eventually { model.reads.freeReadsLeft == 0 && model.reads.isLoading == false }
            model.choose(.photos)
            try await eventually { model.page == .photos }
            service.holdBeforeSend(1)
        } else {
            await model.pressContinue()
            try await eventually { service.sentPages.count == min(count, 2) }
            model.back()
            try await eventually { model.reads.freeReadsLeft == (reason == .aPageIsOut ? 1 : 0) }
            if reason == .aNewNumberIsOnItsWay { service.holdAllowance() }
            service.release(1)
            try await eventually { model.photos.pages.first?.hasFailed == true }
        }

        service.answer(page: 1, .tunes(["Found at last"]))
        await model.pressContinue()
        #expect(model.page == .reading)
        if reason == .aTextIsOut {
            service.release(FakeImportService.text)
            try await eventually { model.textReads.isEmpty }
        }
        service.release(1, 2)
        try await eventually { model.photos.isReading == false }
        #expect(model.photos.stop == nil)
        try await eventually { model.page == .review }
        #expect(titles(model)?.count == count)
        service.releaseAllowance()
    }

    /// The import holds the photos and the answer of the account that it opened for.
    @Test(arguments: [false, true])
    func nothingGoesOutOnceTheAccountHasChanged(isText: Bool) async throws {
        let (connection, service) = (Connection(), FakeImportService())
        service.holdBeforeSend(isText ? FakeImportService.text : 1)
        try await seed(photos: true)
        let model = try await holding(isText ? 0 : 1, service, connection: connection)
        if isText {
            model.back()
            model.choose(.paste)
            model.text = Self.untidyList
            await model.continueFromPaste()
            await press({ await model.allowAI() }, in: model)
        } else {
            await model.pressContinue()
        }
        try await eventually { service.askedPages.count == 1 }

        connection.hasService = false
        service.release(FakeImportService.text, 1)
        if isText {
            try await eventually { model.page == .review }
            #expect(service.sentTexts.isEmpty)
        } else {
            try await eventually { model.photos.isReading == false }
            #expect(service.sentPages.isEmpty)
            #expect(model.photos.stop == .noService)
        }
    }

    @Test(arguments: [false, true])
    func aPageThatIsOutIsCountedOnce(hasAccount: Bool) async throws {
        let service = FakeImportService(limit: 3, hasAccount: hasAccount)
        service.hold(1, 2)
        try await seed(photos: true)
        let model = try await holding(3, service)
        await model.pressContinue()
        try await eventually { service.sentPages.count == 2 }
        model.back()
        try await eventually { model.reads.freeReadsLeft == 1 }
        #expect(model.freeReadsToUse == 1)

        await model.pressContinue()
        service.release(1, 2)
        try await eventually { model.page == .review }
        #expect(titles(model)?.count == 3)
        #expect(service.sentPages.count == 3)
    }

    /// The question about a text can be the first to learn how many reads are left.
    @Test func aPhotoThatWasReadIsNotCountedAgainAfterAText() async throws {
        let service = FakeImportService(limit: 3, isAllowanceKnown: false)
        try await seed(photos: true)
        let model = try await holding(1, service)
        await model.pressContinue()
        try await eventually { model.page == .review && service.allowanceRequests == 2 }
        await model.loadAllowance()
        service.makeAllowanceKnown()

        model.back()
        model.back()
        model.choose(.paste)
        model.text = Self.untidyList
        await model.continueFromPaste()
        #expect(model.page == .permission(.text))
        #expect(model.reads.freeReadsLeft == 2)
        #expect(model.photosToCount == 0)
    }

    @Test func theTunesReadBeforeALimitReachTheReview() async throws {
        let service = FakeImportService(limit: 5)
        try await seed(photos: true)
        let model = try await holding(5, service)
        // Another device used two of the reads after this one asked how many are left.
        service.use(2)
        await model.pressContinue()
        // The limit is noted only after the last answer.
        try await eventually { !model.photos.isReading && model.reads.limitOnPhotos == .freeLimit }

        #expect(model.page == .reading)
        await model.pressContinue()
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
        await model.pressContinue()
        try await eventually { model.photos.isReading == false }

        #expect(service.sentPages.count <= 2)
        #expect(model.photos.pages.allSatisfy { $0.isWaiting })
        #expect(model.page == .reading)
        #expect(model.showsContinue == false)
    }

    /// The API alone knows when the limit of a day is over, so the same photos can be tried again.
    @Test(arguments: [(1, false), (1, true), (3, false)])
    func photosThatMeetTheLimitOfADayCanBeTriedAgain(firstRefused: Int, leavesThePage: Bool) async throws {
        let service = FakeImportService()
        for page in firstRefused...4 { service.answer(page: page, .failure(.dailyLimit)) }
        try await seed(photos: true)
        let model = try await holding(4, service)
        await model.pressContinue()
        try await eventually { model.reads.limitOnPhotos == .dailyLimit && model.reads.isLoading == false }
        #expect(model.page == .reading)
        #expect(model.photoReadingNote == ImportCopy.limitOnPhotos(.dailyLimit, allowance: nil))
        #expect(model.photos.pages.map(\.isRead) == (1...4).map { $0 < firstRefused })
        #expect(model.canRetryPhotos)

        for page in firstRefused...4 { service.answer(page: page, .tunes(["Tune of page \(page)"])) }
        if leavesThePage {
            model.back()
            #expect(model.page == .photos)
            await model.pressContinue()
        } else {
            model.retryPhotos()
        }
        try await eventually { model.page == .review }
        #expect(titles(model) == (1...4).map { "Tune of page \($0)" })
        #expect(model.reads.limitOnPhotos == nil)
    }

    @Test func theLimitOfADayThatStillHoldsShowsAgain() async throws {
        let service = FakeImportService()
        service.answer(page: 1, .failure(.dailyLimit))
        try await seed(photos: true)
        let model = try await holding(1, service)
        await model.pressContinue()
        try await eventually { model.canRetryPhotos }
        model.retryPhotos()
        try await eventually { service.sentPages.count == 2 && model.photos.isReading == false }
        try await eventually { model.canRetryPhotos }
        #expect(model.photoReadingNote != nil)
        #expect(model.photos.pages.count == 1)
    }

    // MARK: The number of reads left

    /// A read that is out counts, whatever number was asked for before it went out.
    @Test(arguments: [false, true], [.tunes(["Found"]), .failure(.timedOut)] as [FakeImportService.Answer])
    func theReadsLeftAreRightWhileAReadIsOut(isText: Bool, answer: FakeImportService.Answer) async throws {
        let service = FakeImportService(limit: 3)
        service.answer(page: 1, answer)
        service.answerText(answer)
        service.hold(1, FakeImportService.text)
        try await seed(photos: true)
        let model = try await holding(isText ? 0 : 1, service)
        #expect(model.roomForPhotos == (isText ? 3 : 2))
        service.holdAllowance()
        if isText {
            model.back()
            model.choose(.paste)
            model.text = Self.untidyList
            await model.pressContinue()
            await press({ await model.allowAI() }, in: model)
        } else {
            await model.pressContinue()
        }
        try await eventually { service.running == 1 }
        #expect(model.reads.freeReadsLeft == 2)
        #expect(model.roomForPhotos == 2)

        // The answer is there, and the new number is not.
        service.release(1, FakeImportService.text)
        try await eventually { model.reads.isLoading }
        var left = 2
        if case .failure = answer { left = 3 }
        #expect(model.reads.freeReadsLeft == left)
        service.releaseAllowance()
        try await eventually { model.reads.isLoading == false }
        #expect(model.reads.freeReadsLeft == left)
    }

    /// The first answer can be older than a read that went out while it was on its way.
    @Test func aReadBeforeTheFirstAnswerIsCounted() async throws {
        let service = FakeImportService(limit: 3)
        let reads = AIReads()
        reads.readDidStart(.photos)
        reads.readDidEnd(.photos, isUsed: true)
        service.use(1)
        service.holdAllowance()
        let load = reads.startLoad(from: service)
        try await eventually { service.allowanceRequests == 1 }
        reads.readDidStart(.photos)
        service.releaseAllowance()
        await load.value
        #expect(reads.freeReadsLeft == 1)
        reads.readDidEnd(.photos, isUsed: true)
        #expect(reads.freeReadsLeft == 1)
    }

    @Test func thePhotosCannotBeChosenWhileTheLastReadIsOut() async throws {
        let service = FakeImportService(limit: 1)
        service.hold(FakeImportService.text)
        try await seed(photos: true)
        let model = await opened(service)
        #expect(model.canChoose(.photos))
        service.holdAllowance()
        model.choose(.paste)
        model.text = Self.untidyList
        await model.pressContinue()
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.sentTexts.count == 1 }
        #expect(model.canChoose(.photos) == false)
        #expect(model.roomForPhotos == 0)
        service.releaseAllowance()
    }

    enum WayToLeave: CaseIterable { case whileItReads, afterItStoppedEarly }

    @Test(arguments: WayToLeave.allCases)
    func theFreeReadsLeftAreRightAfterBack(way: WayToLeave) async throws {
        let service = FakeImportService(limit: 10)
        if way == .whileItReads { service.hold(2) } else { service.answer(page: 3, .failure(.dailyLimit)) }
        try await seed(photos: true)
        let model = try await holding(4, service)
        #expect(model.reads.freeReadsLeft == 10)
        await model.pressContinue()
        switch way {
        case .whileItReads: try await eventually { service.sentPages == [1, 2, 3, 4] }
        case .afterItStoppedEarly: try await eventually { model.photos.isReading == false }
        }

        model.back()
        #expect(model.page == .photos)
        let left = try await service.allowance()
        try await eventually { model.reads.freeReadsLeft == 10 - left.used }
        #expect(left.used >= 2)

        guard way == .whileItReads else { return }
        // The number is asked for again once the last answer is there.
        service.use(3)
        service.release(2)
        try await eventually { model.reads.freeReadsLeft == 3 }
    }

    /// A page that was sent is paid for, so its answer is kept.
    @Test(arguments: [false, true])
    func backLetsThePagesThatWereSentFinish(isRefused: Bool) async throws {
        let service = FakeImportService()
        service.hold(2, 3)
        if isRefused { service.answer(page: 2, .failure(.refused)) }
        try await seed(photos: true)
        let model = try await holding(4, service)
        await model.pressContinue()
        try await eventually { service.sentPages.count == 3 }

        model.back()
        service.release(2, 3)
        try await eventually { model.photos.isReading == false }
        #expect(service.askedPages == [1, 2, 3])
        #expect(model.page == .photos)
        #expect(model.photos.pages.map(\.isRead) == [true, !isRefused, true, false])
        #expect(model.photos.pages.map(\.hasFailed) == [false, isRefused, false, false])

        // Continue tries a page that failed again, and no other.
        service.answer(page: 2, .tunes(["Tune of page 2"]))
        await model.pressContinue()
        try await eventually { model.page == .review }
        #expect(titles(model) == (1...4).map { "Tune of page \($0)" })
        #expect(service.sentPages.sorted() == (isRefused ? [1, 2, 2, 3, 4] : [1, 2, 3, 4]))
    }

    @Test func closingCancelsThePagesThatWereSent() async throws {
        let service = FakeImportService()
        service.hold(1)
        try await seed(photos: true)
        let model = try await holding(1, service)
        await model.pressContinue()
        try await eventually { service.running == 1 }
        model.requestClose()
        model.discard()
        #expect(model.isClosed)
        try await eventually { service.running == 0 }
    }

    // MARK: Reading in the background

    /// Counts the background time that an import holds.
    @MainActor
    private final class BackgroundTime {
        private final class Hold: BackgroundTimeHold {
            private weak var time: BackgroundTime?
            init(_ time: BackgroundTime) { self.time = time }
            func end() { time?.held -= 1 }
        }

        private(set) var held = 0
        private(set) var taken = 0

        func hold() -> any BackgroundTimeHold {
            held += 1
            taken += 1
            return Hold(self)
        }
    }

    /// A page that waits goes by the answer about AI at the time that the app returns.
    @Test(arguments: [false, true])
    func inTheBackgroundOnlyPagesThatWereSentAreRead(isTurnedOffMeanwhile: Bool) async throws {
        let service = FakeImportService()
        service.hold(1, 2)
        try await seed(photos: true)
        let model = try await holding(4, service)
        let time = BackgroundTime()
        model.sentReads.holdBackgroundTime = { _ in time.hold() }
        #expect(model.isReadingWithAI == false)
        await model.pressContinue()
        try await eventually { service.running == 2 }
        #expect(time.held == 1)
        #expect(model.isReadingWithAI)

        model.sentReads.appDidMove(toBackground: true)
        service.release(1)
        try await eventually { service.askedPages == [1, 2, 3] }
        #expect(time.held == 1)
        service.release(2)
        try await eventually { time.held == 0 }
        #expect(model.photos.pages.map(\.isRead) == [true, true, false, false])

        if isTurnedOffMeanwhile { try await allow(.photos, false) }
        #expect(service.sentPages == [1, 2])
        model.sentReads.appDidMove(toBackground: false)
        try await eventually { model.photos.isReading == false && model.reads.isLoading == false }
        #expect(service.sentPages == (isTurnedOffMeanwhile ? [1, 2] : [1, 2, 3, 4]))
        #expect(time.held == 0)
        #expect(model.isReadingWithAI == false)
    }

    /// When the app goes to the background and returns.
    enum TimeOfReturn { case afterContinue, afterAllow, behindTheDiscardQuestionAfterAllow }

    /// The person can have turned AI off on another device while this one was locked. Allow and Continue
    /// needs no sync, but only until then.
    @Test(
        arguments: [
            (.continueOnPhotos, .afterContinue, .bringsANo), (.continueOnPhotos, .afterAllow, .bringsANo),
            (.continueOnText, .afterAllow, .bringsANo), (.continueOnPhotos, .afterAllow, .bringsTheNoBeforeAllow),
            (.continueOnPhotos, .behindTheDiscardQuestionAfterAllow, .bringsANo),
        ] as [(ReadingPress, TimeOfReturn, Syncs.End)])
    func whatWaitedSyncsAgainOnReturn(press: ReadingPress, time: TimeOfReturn, end: Syncs.End) async throws {
        let (service, syncs) = (FakeImportService(limit: nil), Syncs())
        let isBehindQuestion = time == .behindTheDiscardQuestionAfterAllow
        if !isBehindQuestion { service.hold(1, 2) }
        service.tellToWait(FakeImportService.text)
        let (model, makePress) = try await ready(for: press, service, syncs)
        if !press.isText { try await add(photos(2, from: 2), to: model) }
        if time != .afterContinue { try await pullANo(syncs) }
        try await makePress()
        if time != .afterContinue {
            try await eventually { isAskingAboutAI(model) }
            model.readyMainButton(after: model.mainButtonWait)
            let allowing = Task { await model.allowAI() }
            if isBehindQuestion {
                while !model.isReading { await Task.yield() }
                model.requestClose()
                #expect(model.confirmsDiscard)
            } else {
                await allowing.value
            }
        }
        if !isBehindQuestion {
            try await eventually {
                press.isText ? service.waitingPages == [FakeImportService.text] : service.sentPages == [1, 2]
            }
        }
        let syncCount = syncs.count
        #expect(syncCount == (time == .afterContinue ? 1 : 0))

        model.sentReads.appDidMove(toBackground: true)
        service.release(1, 2, FakeImportService.text)
        if !press.isText, !isBehindQuestion {
            try await eventually { service.askedPages == [1, 2, 3] && service.running == 0 }
        }
        syncs.end = end
        model.sentReads.appDidMove(toBackground: false)
        if isBehindQuestion {
            model.confirmsDiscard = false
            try await eventually { service.askedPages.isEmpty == false }
        }
        try await eventually { model.photos.isReading == false && model.textReads.isEmpty }
        let sentPages = press.isText || isBehindQuestion ? [] : [1, 2]
        #expect(service.sentPages == (end == .bringsANo ? sentPages : [1, 2, 3]))
        #expect(service.sentTexts.isEmpty)
        #expect(syncs.count == syncCount + 1)
    }

    /// The phone can lock during the first sync of a press.
    @Test func aSyncThatFailsInTheBackgroundAsksNothing() async throws {
        let (service, syncs) = (FakeImportService(limit: nil), Syncs())
        let (model, makePress) = try await ready(for: .continueOnPhotos, service, syncs)
        syncs.end = .isHeld
        try await makePress()
        try await eventually { syncs.count == 1 }
        model.sentReads.appDidMove(toBackground: true)
        syncs.end = .fails
        try await eventually { syncs.endedCount == 1 }
        syncs.end = .keepsTheYes
        model.sentReads.appDidMove(toBackground: false)
        try await eventually { model.photos.isReading == false }
        #expect(service.sentPages == [1])
        #expect(isAskingAboutAI(model) == false)
    }

    /// The page of the read stays on screen to say why, for as long as the person leaves it.
    @Test func theDisplayCanSleepOnceTheReviewCannotOpen() async throws {
        let service = FakeImportService()
        service.hold(FakeImportService.text)
        let model = await opened(service)
        model.choose(.paste)
        model.text = Self.untidyList
        await model.pressContinue()
        await press({ await model.allowAI() }, in: model)
        try await eventually { service.running == 1 }
        try store.close()
        service.release(FakeImportService.text)
        try await eventually { model.failure != nil }
        #expect(model.page == .reading)
        #expect(model.isReadingWithAI == false)
    }

    /// Closing covers sign-out and another account, which close the import too.
    @Test(arguments: [.photos, .text] as [AIReadKind])
    func closingEndsTheBackgroundTime(kind: AIReadKind) async throws {
        let service = FakeImportService()
        service.hold(1, FakeImportService.text)
        try await seed(photos: true)
        let model = kind == .photos ? try await holding(1, service) : await opened(service)
        let time = BackgroundTime()
        model.sentReads.holdBackgroundTime = { _ in time.hold() }
        if kind == .text {
            model.choose(.paste)
            model.text = Self.untidyList
        }
        await model.pressContinue()
        if kind == .text { await press({ await model.allowAI() }, in: model) }
        try await eventually { service.running == 1 }
        #expect(model.isReadingWithAI)

        // The system can have ended the hold, so each return takes a new one.
        model.sentReads.appDidMove(toBackground: true)
        model.sentReads.appDidMove(toBackground: false)
        #expect(time.taken == 2)
        #expect(time.held == 1)

        model.sheetDidClose(platformCoversSheets: true)
        #expect(time.held == 0)
        #expect(model.isReadingWithAI == false)
        try await eventually { service.running == 0 }
        #expect(time.held == 0)
    }

    // MARK: Choosing photos

    @Test func aPhotoThatCannotBeOpenedDoesNotStopTheOthers() async throws {
        try await seed(photos: true)
        let model = try await holding(0, FakeImportService())
        let broken = ChosenPhoto(name: "Photo 2") { throw PreparedScan.Error.undecodable }
        try await add(photos(1) + [broken] + photos(1, from: 3), to: model)

        #expect(model.photos.pages.count == 2)
        #expect(model.failure == ScanCopy.unreadable(["Photo 2"]))
        #expect(model.isReadyToContinue)
    }

    /// The system draws the part of a photo that a broken download left, on gray.
    @Test func onlyHalfOfAPhotoIsNotSent() async throws {
        try await seed(photos: true)
        let model = await opened(FakeImportService())
        let context = try #require(
            CGContext(
                data: nil, width: 600, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for line in 0..<80 {
            context.setFillColor(gray: Double(line % 7) / 7, alpha: 1)
            context.fill([CGRect(x: line * 5, y: line * 10, width: 200, height: 10)])
        }
        let whole = try PageImage.make(from: try #require(context.makeImage())).jpeg
        let (cut, page) = (root.url.appending(path: "cut.jpg"), root.url.appending(path: "page.jpg"))
        try whole.prefix(whole.count / 2).write(to: cut)
        // Some cameras put more after the photo.
        try (whole + Data(count: 100)).write(to: page)

        model.openFiles([cut, page])
        try await eventually { model.page == .photos && model.photos.isPreparing == false }
        #expect(model.photos.pages.count == 1)
        #expect(model.failure == ScanCopy.unreadable(["cut.jpg"]))
    }

    private final class Original: Sendable {}

    private func photo(from original: Original) -> ChosenPhoto {
        ChosenPhoto(name: "Photo 1") {
            defer { _ = original }
            return try PageImage.make(from: Self.image(gray: 1))
        }
    }

    /// An original can be far larger than its page, and a person can give many at once.
    @Test func anOriginalIsLetGoOnceItsPageIsReady() async throws {
        try await seed(photos: true)
        let model = try await holding(0, FakeImportService())
        let (next, startNext) = AsyncStream.makeStream(of: Void.self)
        let waiting = ChosenPhoto(name: "Photo 2") {
            for await _ in next {}
            return try PageImage.make(from: Self.image(gray: 2))
        }
        var original: Original? = Original()
        weak let kept = original
        model.addPhotos([photo(from: try #require(original)), waiting])
        original = nil

        try await eventually { model.photos.pages.first?.image != nil && kept == nil }
        #expect(model.photos.isPreparing)
        startNext.finish()
        try await eventually { model.photos.isPreparing == false }
    }

    /// Each image of a long scan takes much memory.
    @Test func onlyTheScannedPagesWithRoomAreMade() async throws {
        try await seed(photos: true)
        let model = try await holding(0, FakeImportService(limit: 2))
        var made: [Int] = []
        let scan = ScannedPages(count: 5) { place in
            made.append(place)
            return Self.image(gray: place)
        }
        try await add(ChosenPhoto.scanned(scan), to: model)
        #expect(made == [0, 1])
        #expect(model.photos.pages.count == 2)
    }

    @Test(arguments: [(limit: 2, held: 2), (limit: nil, held: 20)] as [(limit: Int?, held: Int)])
    func noMorePhotosAreTakenThanCanBeRead(limit: Int?, held: Int) async throws {
        try await seed(photos: true)
        let model = try await holding(1, FakeImportService(limit: limit))
        try await add(photos(24, from: 2), to: model)
        #expect(model.photos.pages.count == held)
        #expect(model.roomForPhotos == 0)
        model.requestPicker(.library)
        // It asks for nothing, not even the stored answer.
        #expect(model.isReading == false)
        #expect(model.requestedPicker == nil)
    }

    /// Which limit leaves photos out, by the reads left, the photos there are, and the ones chosen now.
    struct ChosenPhotos: Sendable {
        let used: Int
        let limit: Int?
        let before: Int
        let chosen: Int
        let added: Int
        let reason: PhotosLimit?

        init(used: Int = 0, limit: Int?, before: Int = 0, chosen: Int, added: Int, _ reason: PhotosLimit?) {
            self.used = used
            self.limit = limit
            self.before = before
            self.chosen = chosen
            self.added = added
            self.reason = reason
        }
    }

    @Test(arguments: [
        ChosenPhotos(limit: 3, chosen: 3, added: 3, nil),
        ChosenPhotos(limit: 3, chosen: 5, added: 3, .freeReads(left: 3)),
        ChosenPhotos(limit: 3, before: 2, chosen: 4, added: 1, .freeReads(left: 3)),
        ChosenPhotos(limit: 3, before: 3, chosen: 1, added: 0, .freeReads(left: 3)),
        ChosenPhotos(used: 2, limit: 3, chosen: 2, added: 1, .freeReads(left: 1)),
        ChosenPhotos(limit: 100, chosen: 21, added: 20, .oneImport(20)),
        ChosenPhotos(limit: nil, before: 19, chosen: 2, added: 1, .oneImport(20)),
        ChosenPhotos(limit: nil, before: 20, chosen: 1, added: 0, .oneImport(20)),
        ChosenPhotos(used: 295, limit: nil, chosen: 8, added: 5, .month(left: 5)),
        ChosenPhotos(used: 295, limit: nil, before: 5, chosen: 1, added: 0, .month(left: 5)),
    ])
    func theLimitThatLeavesPhotosOutIsNamed(_ given: ChosenPhotos) async throws {
        try await seed(photos: true)
        let model = try await holding(given.before, FakeImportService(used: given.used, limit: given.limit))
        try await add(photos(given.chosen, from: given.before + 1), to: model)
        #expect(model.photos.pages.count == given.before + given.added)
        #expect(model.failure == given.reason.map { ImportCopy.photosLeftOut(added: given.added, limit: $0) })
    }

    @Test(arguments: [false, true])
    func droppedPhotosPastTheRoomAreNamed(isAllowed: Bool) async throws {
        try await seed(photos: isAllowed)
        let model = await opened(FakeImportService(limit: 3))
        model.openFiles(try (1...2).map { try photoFile("\($0).jpg") })
        if !isAllowed {
            try await eventually { isAskingAboutAI(model) }
            model.openFiles(try (3...5).map { try photoFile("\($0).jpg") })
            await press({ await model.allowAI() }, in: model)
        } else {
            try await eventually { model.page == .photos }
            model.openFiles(try (3...5).map { try photoFile("\($0).jpg") })
        }
        try await eventually { model.photos.pages.count == 3 && model.photos.isPreparing == false }
        let added = isAllowed ? 1 : 3
        #expect(model.failure == ImportCopy.photosLeftOut(added: added, limit: .freeReads(left: 3)))
    }

    enum LimitDuringARead: CaseIterable { case lastReadIsOut, lastReadIsUsed, limitOnThePage }

    /// The page of a read says which limit leaves dropped photos out, once.
    @Test(arguments: LimitDuringARead.allCases)
    func photosDroppedOnThePageOfAReadAreNotLostWithNoWord(limit: LimitDuringARead) async throws {
        let service = FakeImportService(limit: 1)
        service.hold(1)
        // The page stays, as no review opens.
        service.answer(page: 1, .failure(limit == .limitOnThePage ? .dailyLimit : .refused))
        try await seed(photos: true)
        let model = try await holding(1, service)
        await model.pressContinue()
        try await eventually { service.sentPages == [1] }
        if limit != .lastReadIsOut {
            service.release(1)
            // The limit is noted only after the last answer.
            try await eventually {
                !model.photos.isReading && !model.reads.isLoading && model.photosNote != nil
            }
        }
        #expect((model.photoReadingNote != nil) == (limit == .limitOnThePage))
        model.openFiles([try photoFile("page.jpg")])
        #expect(model.photos.pages.count == 1)
        let note = try #require(model.photosNote)
        #expect(model.failure == (limit == .limitOnThePage ? nil : note))
    }

    /// The two messages are about different photos.
    @Test func aPhotoThatCannotBeOpenedDoesNotHideThatOthersWereLeftOut() async throws {
        try await seed(photos: true)
        let model = try await holding(0, FakeImportService(limit: 2))
        let broken = ChosenPhoto(name: "Photo 1") { throw PreparedScan.Error.undecodable }
        try await add([broken] + photos(2, from: 2), to: model)
        let failure = try #require(model.failure)
        #expect(failure.contains(ScanCopy.unreadable(["Photo 1"])))
        #expect(failure.contains(ImportCopy.photosLeftOut(added: 2, limit: .freeReads(left: 2))))
    }

    // MARK: Removing a photo

    private func removePhoto(_ number: Int, in model: ImportModel) throws {
        model.removePhoto(try #require(model.photos.pages.dropFirst(number - 1).first).id)
    }

    @Test func aRemovedPhotoIsNotSentAndTheOthersAreNumberedAgain() async throws {
        let service = FakeImportService(limit: 3)
        try await seed(photos: true)
        let model = try await holding(3, service)
        #expect(model.roomForPhotos == 0)
        let kept = model.photos.pages.dropFirst().map(\.id)
        try removePhoto(1, in: model)
        #expect(model.photos.pages.map(\.id) == kept)
        #expect(model.freeReadsToUse == 2)
        #expect(model.roomForPhotos == 1)

        await model.pressContinue()
        try await eventually { model.page == .review }
        #expect(service.sentPages == [1, 2])
        #expect(model.review?.rows.map(\.tune.page) == [1, 2])
    }

    @Test func aPhotoIsRemovedWhileItIsPrepared() async throws {
        try await seed(photos: true)
        let model = try await holding(0, FakeImportService())
        model.addPhotos(photos(3))
        try removePhoto(2, in: model)
        try await eventually { model.photos.isPreparing == false }
        #expect(model.photos.pages.count == 2)
        #expect(model.failure == nil)
    }

    /// An answer that is there or on its way is paid for.
    @Test func onlyAPhotoWithNoAnswerCanBeRemoved() async throws {
        let service = FakeImportService()
        service.answer(page: 2, .failure(.refused))
        service.hold(3)
        try await seed(photos: true)
        let model = try await holding(4, service)
        service.holdBeforeSend(4)
        await model.pressContinue()
        try await eventually { service.sentPages == [1, 2, 3] && model.photos.pages[1].hasFailed }
        try removePhoto(2, in: model)
        #expect(model.photos.pages.count == 4)

        model.back()
        #expect(model.page == .photos)
        service.release(4)
        try await eventually { model.photos.pages[3].isWaiting }
        #expect(model.photos.pages.map(\.canBeRemoved) == [false, true, false, true])
        try removePhoto(1, in: model)
        try removePhoto(3, in: model)
        #expect(model.photos.pages.count == 4)
        try removePhoto(4, in: model)
        try removePhoto(2, in: model)
        #expect(model.photos.pages.count == 2)
        service.release(3)
        try await eventually { model.photos.isAllRead }
    }

    /// The buttons on screen can be of the photos before the last press.
    @Test func aSecondPressForARemovedPhotoDoesNothing() async throws {
        try await seed(photos: true)
        let model = try await holding(3, FakeImportService())
        let ids = model.photos.pages.map(\.id)
        #expect(ids.map(model.photos.removablePage(nextTo:)) == [ids[1], ids[2], ids[1]])
        #expect(model.removePhoto(ids[2]))
        #expect(model.photos.removablePage(nextTo: ids[2]) == nil)
        #expect(model.removePhoto(ids[2]) == false)
        #expect(model.photos.pages.map(\.id) == [ids[0], ids[1]])
    }

    /// The API alone knows when the limit of a day is over, and it takes a photo to ask.
    @Test(arguments: [false, true])
    func removingTheLastUnreadPhotoEndsTheLimitOfADay(leavesAPhotoWithNoTunes: Bool) async throws {
        let service = FakeImportService()
        let last = leavesAPhotoWithNoTunes ? 2 : 1
        service.answer(page: 1, .tunes([]))
        service.answer(page: last, .failure(.dailyLimit))
        try await seed(photos: true)
        let model = try await holding(last, service)
        await model.pressContinue()
        try await eventually { model.canRetryPhotos }
        model.back()
        try removePhoto(last, in: model)
        #expect(model.roomForPhotos > 0)
        if leavesAPhotoWithNoTunes {
            await model.pressContinue()
            #expect(model.page == .reading)
            #expect(model.photoReadingNote == nil)
            #expect(model.canRetryPhotos == false)
            model.back()
        }
        model.back()
        #expect(model.page == .source)
        #expect(model.canChoose(.photos))
    }

    @Test(arguments: [false, true], [false, true])
    func aRemovedPhotoKeepsTheReviewOfTheOthers(isEdited: Bool, leavesAnUnreadPhoto: Bool) async throws {
        let service = FakeImportService()
        service.answer(page: 1, .failure(.refused))
        service.answer(page: 3, .failure(.refused))
        try await seed(photos: true)
        let model = try await holding(leavesAnUnreadPhoto ? 3 : 2, service)
        await model.pressContinue()
        try await eventually { model.photos.isReading == false }
        await model.pressContinue()
        #expect(model.review?.rows.map(\.tune.page) == [2])
        if isEdited { model.review?.setTitle("Edited", row: "row-0") }
        model.back()
        model.back()
        #expect(model.page == .photos)
        try removePhoto(1, in: model)
        // The row still leads to its own photo.
        #expect(model.review?.rows.map(\.tune.page) == [1])
        #expect(model.review?.isEdited == isEdited)

        service.answer(page: 2, .tunes(["Tune of page 3"]))
        await model.pressContinue()
        #expect(model.confirmsDiscard == false)
        if isEdited {
            #expect(model.page == (leavesAnUnreadPhoto ? .reading : .review))
            #expect(titles(model) == ["Edited"])
        } else {
            try await eventually { model.page == .review }
            #expect(titles(model) == (leavesAnUnreadPhoto ? ["Tune of page 2", "Tune of page 3"] : ["Tune of page 2"]))
        }
    }

    private func photoFile(_ name: String) throws -> URL {
        let file = root.url.appending(path: name)
        try PageImage.make(from: Self.image(gray: 9)).jpeg.write(to: file)
        return file
    }

    @Test func droppedPhotosWaitForTheAnswer() async throws {
        let (first, second) = (try photoFile("first.jpg"), try photoFile("second.jpg"))
        try await seed()
        let model = await opened(FakeImportService())
        model.openFiles([first])
        try await eventually { model.page == .permission(.photos) }
        #expect(model.photos.pages.isEmpty)
        #expect(model.hasSomethingToLose)

        // More photos join the ones that wait, and the question stays.
        model.openFiles([second])
        #expect(model.page == .permission(.photos))
        #expect(model.isReading == false)

        // Back would drop them.
        model.back()
        #expect(model.confirmsDiscard)
        #expect(model.page == .permission(.photos))
        model.confirmsDiscard = false
        // So would a file that opens in their place.
        model.openFiles([root.url.appending(path: "tunes.txt")])
        #expect(model.confirmsDiscard)
        #expect(model.page == .permission(.photos))
        model.confirmsDiscard = false

        await press({ await model.allowAI() }, in: model)
        #expect(model.page == .photos)
        try await eventually { model.photos.isPreparing == false }
        #expect(model.photos.pages.count == 2)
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
        await model.pressContinue()
        #expect(model.page == .photos)
        #expect(model.failure == ImportCopy.offline)
        #expect(service.sentPages.isEmpty)
    }

    // MARK: Losing work

    @Test func theSamePhotosOpenTheReviewWithItsEdits() async throws {
        let service = FakeImportService()
        try await seed(photos: true)
        let model = try await holding(1, service)
        await model.pressContinue()
        try await eventually { model.page == .review }
        let row = try #require(model.review?.rows.first?.key)
        model.review?.setTitle("Edited", row: row)
        model.back()
        await model.pressContinue()
        #expect(titles(model) == ["Edited"])

        model.back()
        try await add(photos(1, from: 2), to: model)
        await model.pressContinue()
        #expect(model.confirmsDiscard)
        #expect(service.sentPages == [1])
        model.discard()
        try await eventually { model.page == .review }
        #expect(titles(model) == ["Tune of page 1", "Tune of page 2"])
        #expect(service.sentPages == [1, 2])
    }

    /// A model on the review of two photos, of which the second one failed.
    private func reviewingAfterAFailure(_ service: FakeImportService, isEdited: Bool) async throws -> ImportModel {
        service.answer(page: 2, .failure(.refused))
        try await seed(photos: true)
        let model = try await holding(2, service)
        await model.pressContinue()
        try await eventually { model.photos.isReading == false }
        await model.pressContinue()
        #expect(model.page == .review)
        if isEdited { model.review?.setTitle("Edited", row: try #require(model.review?.rows.first?.key)) }
        return model
    }

    @Test(arguments: [false, true])
    func editsStayInReachWhenAPageWasNotRead(addsAPhoto: Bool) async throws {
        let service = FakeImportService()
        let model = try await reviewingAfterAFailure(service, isEdited: true)
        // Back leads to the page that says what was not read.
        model.back()
        #expect(model.page == .reading)
        model.back()
        #expect(model.page == .photos)
        if addsAPhoto { try await add(photos(1, from: 3), to: model) }
        await model.pressContinue()
        #expect(model.confirmsDiscard == addsAPhoto)
        #expect(model.page == (addsAPhoto ? .photos : .reading))
        if !addsAPhoto {
            await model.pressContinue()
            #expect(model.page == .review)
        }
        #expect(titles(model) == ["Edited"])
        #expect(service.sentPages.sorted() == [1, 2])
    }

    @Test func continueReadsThePageThatFailedAfterAReview() async throws {
        let service = FakeImportService()
        let model = try await reviewingAfterAFailure(service, isEdited: false)
        model.back()
        #expect(model.page == .reading)
        model.back()
        service.answer(page: 2, .tunes(["Found at last"]))
        await model.pressContinue()
        try await eventually { model.page == .review }
        #expect(titles(model) == ["Tune of page 1", "Found at last"])

        // Every page has its answer now.
        model.back()
        #expect(model.page == .photos)
    }

    @Test(arguments: [false, true])
    func aPageCanBeReadAgainBesideAnEditedReview(findsTunes: Bool) async throws {
        let service = FakeImportService()
        let model = try await reviewingAfterAFailure(service, isEdited: true)
        model.back()
        service.answer(page: 2, .tunes(findsTunes ? ["Found at last"] : []))
        service.hold(2)
        try retryPage(2, in: model)
        try await eventually { service.sentPages.count == 3 }
        // Leaving the read and going on leads back to it.
        model.back()
        #expect(model.page == .photos)
        await model.pressContinue()
        #expect(model.page == .reading)
        #expect(model.photos.isReading)
        service.release(2)
        try await eventually { model.photos.isReading == false }
        #expect(model.page == .reading)

        await model.pressContinue()
        #expect(model.confirmsDiscard == findsTunes)
        if findsTunes {
            #expect(titles(model) == ["Edited"])
            model.discard()
            try await eventually { model.page == .review }
            #expect(titles(model) == ["Tune of page 1", "Found at last"])
        } else {
            #expect(model.page == .review)
            #expect(titles(model) == ["Edited"])
        }
        #expect(service.sentPages.count == 3)
    }

    /// A photo that gave no tunes changes nothing in the review, so there is nothing to ask.
    @Test func aPhotoWithNoTunesAsksNothingAboutAnEditedReview() async throws {
        let service = FakeImportService()
        service.answer(page: 3, .tunes([]))
        let model = try await reviewingAfterAFailure(service, isEdited: true)
        model.back()
        try await add(photos(1, from: 3), to: model)
        try await eventually { model.photos.pages.last?.isRead == true && model.photos.isReading == false }
        await model.pressContinue()
        #expect(model.page == .review)

        model.back()
        model.back()
        #expect(model.page == .photos)
        await model.pressContinue()
        #expect(model.confirmsDiscard == false)
        #expect(model.page == .reading)
        await model.pressContinue()
        #expect(model.page == .review)
        #expect(titles(model) == ["Edited"])
    }

    @Test func theQuestionAboutAIKeepsAnEditedReview() async throws {
        let service = FakeImportService()
        let model = try await reviewingAfterAFailure(service, isEdited: true)
        try await allow(.photos, false)
        model.back()
        try retryPage(2, in: model)
        try await eventually { model.page == .permission(.photos) }
        model.declineAI()
        try await eventually { model.page == .review }
        #expect(titles(model) == ["Edited"])
        #expect(model.confirmsDiscard == false)
        #expect(service.sentPages.count == 2)
    }

    /// The question comes before something is sent, and never before tunes that were read already.
    @Test(arguments: [false, true])
    func tunesThatWereReadShowBeforeTheQuestionAboutAI(opensAPicker: Bool) async throws {
        let service = FakeImportService()
        let model = try await reviewingAfterAFailure(service, isEdited: false)
        try await allow(.photos, false)
        model.back()
        model.back()
        if opensAPicker {
            model.back()
            model.choose(.photos, with: .library)
            try await eventually { !model.isReading }
            #expect(model.page == .photos)
            #expect(model.requestedPicker == nil)
        }
        #expect(model.page == .photos)
        await model.pressContinue()
        #expect(model.page == .reading)
        #expect(model.photos.tunes.isEmpty == false)
        #expect(service.sentPages.count == 2)

        // To send the other page takes a new yes.
        try retryPage(2, in: model)
        try await eventually { model.page == .permission(.photos) }
        #expect(service.sentPages.count == 2)
    }

    @Test func aPhotoAddedOfflineIsReadOnceTheConnectionIsBack() async throws {
        let connection = Connection()
        let service = FakeImportService()
        try await seed(photos: true)
        let model = try await holding(1, service, connection: connection)
        await model.pressContinue()
        try await eventually { model.page == .review }
        model.back()
        connection.isOffline = true
        try await add(photos(1, from: 2), to: model)
        await model.pressContinue()
        #expect(titles(model) == ["Tune of page 1"])

        // The page says why the photo was not read.
        model.back()
        #expect(model.page == .reading)
        #expect(model.canRetryPhotos)
        model.back()
        connection.isOffline = false
        await model.pressContinue()
        try await eventually { titles(model) == ["Tune of page 1", "Tune of page 2"] }
        #expect(service.sentPages == [1, 2])
    }

    /// A model on the review of the first of four photos, with the second and third one out.
    private func reviewingDuringARead(_ service: FakeImportService) async throws -> ImportModel {
        service.hold(2, 3)
        try await seed(photos: true)
        let model = try await holding(4, service)
        await model.pressContinue()
        try await eventually { service.sentPages.count == 3 && model.photos.tunes.count == 1 }
        model.back()
        try await allow(.photos, false)
        await model.pressContinue()
        #expect(model.page == .reading)
        #expect(model.canContinue == false)
        await model.goOnToPhotoReview()
        #expect(model.page == .review)
        return model
    }

    /// The person paid for a page that is out, or whose tunes came after the review opened.
    @Test(arguments: [false, true])
    func anAnswerThatTheReviewDoesNotHoldStaysAfterAdd(comesBeforeAdd: Bool) async throws {
        let service = FakeImportService()
        let model = try await reviewingDuringARead(service)
        if comesBeforeAdd {
            service.release(2, 3)
            try await eventually { model.photos.isReading == false }
        }
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(model.page == .done(added: 1, merged: 0))
        #expect(model.photos.pages.count == 3)

        service.release(2, 3)
        try await eventually { model.photos.isReading == false }
        #expect(model.photos.tunes.map(\.title) == ["Tune of page 2", "Tune of page 3"])
        #expect(model.photos.pages.map(\.isWaiting) == [false, false, true])
        #expect(model.hasSomethingToLose)
    }

    /// The tunes are in the catalog, so the last page asks nothing, whatever is left of the photos.
    @Test func theLastPageClosesAtOnceAndCancelsTheReads() async throws {
        let service = FakeImportService()
        let model = try await reviewingDuringARead(service)
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(model.hasSomethingToLose)
        #expect(service.running == 2)
        model.requestClose()
        #expect(model.confirmsDiscard == false)
        #expect(model.isClosed)
        #expect(model.photos.pages.isEmpty)
        try await eventually { service.running == 0 }
    }

    /// A person can leave a photo that is read, and import a pasted list meanwhile.
    @Test(arguments: [false, true], [false, true])
    func aPageThatIsOutAtAddIsNotLost(hasTunes: Bool, isAnsweredFirst: Bool) async throws {
        let service = FakeImportService()
        service.hold(1)
        if !hasTunes { service.answer(page: 1, .tunes([])) }
        try await seed(photos: true)
        let model = try await holding(1, service)
        await model.pressContinue()
        try await eventually { service.sentPages == [1] }
        model.back()
        model.back()
        model.choose(.paste)
        model.text = "Sally Ann\nCluck Old Hen"
        await model.pressContinue()
        #expect(model.page == .review)
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        if isAnsweredFirst {
            service.release(1)
            try await eventually { model.photos.isReading == false }
        }

        try await openPhotosOfNextImport(model)
        #expect(model.photos.pages.count == 1)
        await model.pressContinue()
        service.release(1)
        try await eventually { model.photos.isReading == false }
        if hasTunes {
            try await eventually { model.page == .review }
            #expect(titles(model) == ["Tune of page 1"])
        } else {
            // The page says that the photo has no tunes.
            #expect(model.page == .reading)
            #expect(model.photos.pages.first?.tunes?.isEmpty == true)
        }
        #expect(service.sentPages == [1])
    }

    private func openPhotosOfNextImport(_ model: ImportModel) async throws {
        model.readyMainButton(after: model.mainButtonWait)
        model.importAnotherList()
        #expect(model.hasSomethingToLose)
        model.choose(.photos)
        try await eventually { model.page == .photos }
    }

    /// Only what was read goes with Add.
    @Test(arguments: [ImportFailure.dailyLimit, .refused])
    func photosThatWereNotReadStayForTheNextImport(failure: ImportFailure) async throws {
        let service = FakeImportService(limit: 10)
        for page in 3...4 { service.answer(page: page, .failure(failure)) }
        try await seed(photos: true)
        let model = try await holding(4, service)
        await model.pressContinue()
        try await eventually { model.photos.isReading == false && model.page == .reading }
        await model.pressContinue()
        #expect(titles(model)?.count == 2)
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(model.photos.pages.count == 2)
        #expect(model.photos.pages.contains(where: \.isRead) == false)

        try await openPhotosOfNextImport(model)
        try await eventually { model.reads.isLoading == false }
        #expect(model.reads.freeReadsLeft == (failure == .refused ? 6 : 8))
        #expect(model.freeReadsToUse == 2)
        model.requestClose()
        #expect(model.confirmsDiscard)
        model.confirmsDiscard = false

        let sentBefore = service.sentPages.count
        await model.pressContinue()
        try await eventually { model.page == .review }
        #expect(service.sentPages.dropFirst(sentBefore) == [1, 2])
        #expect(titles(model) == ["Tune of page 1", "Tune of page 2"])
    }

    /// A photo that is opened slowly has no page image as the others are added.
    @Test func aPhotoThatIsPreparedDuringAddStays() async throws {
        let service = FakeImportService()
        try await seed(photos: true)
        let model = try await holding(1, service)
        let (gate, gateHold) = AsyncStream.makeStream(of: Void.self)
        defer { gateHold.finish() }
        await model.pressContinue()
        try await eventually { model.page == .review }
        let photo = photos(1, from: 2)[0]
        model.photos.add([
            ChosenPhoto(name: photo.name) {
                for await _ in gate {}
                return try await photo.load()
            }
        ]) { _ in }
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        gateHold.finish()
        try await eventually { model.photos.pages.count == 1 && model.photos.isPreparing == false }
    }

    @Test func aReviewThatOpensDuringAReadLeadsBackToIt() async throws {
        let service = FakeImportService()
        let model = try await reviewingDuringARead(service)
        model.back()
        #expect(model.page == .reading)
        #expect(model.photos.isReading)
        model.readyMainButton(after: model.mainButtonWait)
        service.release(2, 3)
        try await eventually { model.photos.isReading == false }
        #expect(model.page == .reading)
        // Continue came under a press that was not meant for it.
        #expect(model.canContinue == false)
        await model.pressContinue()
        #expect(titles(model) == (1...3).map { "Tune of page \($0)" })
    }

    @Test func aReadThatEndsWaitsForTheDiscardQuestion() async throws {
        let service = FakeImportService()
        service.hold(1)
        try await seed(photos: true)
        let model = try await holding(1, service)
        await model.pressContinue()
        try await eventually { service.sentPages == [1] }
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
        model.sheetDidClose(platformCoversSheets: true)
        await model.photos.preparing?.value
        #expect(model.photos.pages.isEmpty)
    }

    /// The camera covers the whole sheet, which then only disappears.
    @Test func theCameraOverTheSheetStopsNothing() async throws {
        let service = FakeImportService()
        service.hold(1)
        try await seed(photos: true)
        let model = try await holding(1, service)
        await model.pressContinue()
        model.requestedPicker = .camera
        model.sheetDidClose(platformCoversSheets: true)
        #expect(model.photos.isRunning)
        #expect(model.photos.pages.count == 1)

        model.requestedPicker = nil
        model.sheetDidClose(platformCoversSheets: true)
        #expect(model.photos.isRunning == false)
        #expect(model.photos.pages.isEmpty)
    }

    @Test func photosThatWereImportedAreGone() async throws {
        try await seed(photos: true)
        let model = try await holding(1, FakeImportService())
        await model.pressContinue()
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
