import CrosstuneAnalytics
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import GRDB
import Testing

@testable import CrosstuneCommands
@testable import CrosstuneUI

#if os(macOS)
    import AppKit
#endif

@MainActor
struct ImportModelTests {
    private let root = TemporaryRoot()
    private let store: CrosstuneStore

    init() throws {
        store = try root.open()
    }

    private func seed(
        titles: [String] = [], instruments: [String] = ["violin"],
        newTuneStatus: String = UserSettings.defaultNewTuneStatus
    ) async throws {
        try await store.write { writer in
            try writer.put(
                UserSettings(
                    id: settingsID(clerkUserID: store.userID), createdAt: noon, audioQuality: "standard",
                    instruments: instruments, newTuneGenre: "Bluegrass", newTuneStatus: newTuneStatus), at: noon)
            for title in titles {
                let tune = Tune(id: UUID().uuidString, createdAt: noon, title: title)
                try writer.put(tune, at: noon)
                try writer.put(UserTune(createdAt: noon, tuneID: tune.id, status: "known"), at: noon)
            }
        }
    }

    private func opened(
        analytics: AnalyticsClient = .noop, entry: ImportEntry = .settings, isOffline: Bool = false,
        hasImportService: Bool = true
    ) -> ImportModel {
        let model = ImportModel(
            store: store, analytics: analytics, entry: entry, googleClientID: "test.apps.googleusercontent.com",
            isOffline: { isOffline }, importService: { hasImportService ? FakeImportService() : nil })
        model.didOpen()
        return model
    }

    /// A model whose review shows the pasted `text`, as after Continue.
    private func reviewing(_ text: String, analytics: AnalyticsClient = .noop) async -> ImportModel {
        let model = opened(analytics: analytics)
        model.choose(.paste)
        model.text = text
        await model.continueFromPaste()
        return model
    }

    private func storedTunes() async throws -> [(tune: Tune, userTune: UserTune)] {
        try await store.read { db in
            let userTunes = try UserTune.fetchAll(db)
            return try Tune.order(Tune.CodingKeys.title).fetchAll(db).compactMap { tune in
                userTunes.first { $0.tuneID == tune.id }.map { (tune, $0) }
            }
        }
    }

    // MARK: Sources

    /// The sources that are open with and without a connection and the import service, and what the
    /// page says about the others.
    nonisolated static let openSources: [(isOffline: Bool, hasService: Bool, open: Set<ImportSource>, note: String?)] =
        [
            (false, true, Set(ImportSource.allCases), nil),
            (true, true, [.paste, .file], ImportCopy.offline),
            (true, false, [.paste, .file], ImportCopy.offline),
            (false, false, [.googleSheets, .paste, .file], ImportCopy.photosAndLinksUnavailable),
        ]

    @Test("offline sources cannot be chosen", arguments: openSources)
    func offlineSourcesCannotBeChosen(
        isOffline: Bool, hasService: Bool, open: Set<ImportSource>, note: String?
    ) async throws {
        for source in ImportSource.allCases {
            let model = opened(isOffline: isOffline, hasImportService: hasService)
            #expect(model.canChoose(source) == open.contains(source))
            model.choose(source)
            // Photos open only once the stored answer about AI is read.
            try await eventually { model.isReading == false }
            let page = source == .photos ? ImportPage.permission(.photos) : source.page
            #expect(model.page == (open.contains(source) ? page : .source))
        }
        #expect(opened(isOffline: isOffline, hasImportService: hasService).sourcesNote == note)
    }

    /// The page of the sources says why photos cannot be read. Other pages do not.
    @Test(arguments: [ImportSource?.none, .paste])
    func aFailureThatThePageSaysAlreadyShowsOnce(source: ImportSource?) async throws {
        let model = opened(isOffline: true)
        if let source { model.choose(source) }
        model.openFiles([root.url.appending(path: "page.jpg")])
        #expect(model.failure == ImportCopy.offline)
        #expect(model.failureOverPage == (source == nil ? nil : ImportCopy.offline))
        model.failure = ImportCopy.fileNotReadable
        #expect(model.failureOverPage == ImportCopy.fileNotReadable)
    }

    // MARK: Closing

    @Test("leaving asks once there is something to lose")
    func leavingAsksOnceThereIsSomethingToLose() async throws {
        try await seed()
        let untouched = opened()
        untouched.choose(.paste)
        untouched.text = " \n"
        untouched.requestClose()
        #expect(untouched.confirmsDiscard == false)
        #expect(untouched.isClosed)

        let typed = opened()
        typed.choose(.paste)
        typed.text = "Cluck Old Hen"
        typed.back()
        #expect(typed.hasSomethingToLose)
        typed.requestClose()
        #expect(typed.confirmsDiscard)
        #expect(typed.isClosed == false)
        typed.confirmsDiscard = false
        #expect(typed.isClosed == false)
        #expect(typed.text == "Cluck Old Hen")
        typed.requestClose()
        typed.discard()
        #expect(typed.isClosed)

        let added = await reviewing("Cluck Old Hen")
        added.readyMainButton(after: added.mainButtonWait)
        try await added.add()
        #expect(added.hasSomethingToLose == false)
        added.requestClose()
        #expect(added.confirmsDiscard == false)
        #expect(added.isClosed)
    }

    /// Everywhere else the text that is left in Paste brings the question.
    @Test(arguments: [false, true])
    func theLastPageClosesAtOnceWithTextLeftInPaste(importsAnother: Bool) async throws {
        try await seed()
        let model = opened()
        model.choose(.paste)
        model.text = "Sally Goodin"
        model.readFile = { _ in Data("Cluck Old Hen".utf8) }
        model.openFiles([root.url.appending(path: "tunes.txt")])
        try await eventually { model.page == .review }
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(model.text == "Sally Goodin")
        #expect(model.asksBeforeClosing == false)

        if importsAnother {
            model.readyMainButton(after: model.mainButtonWait)
            model.importAnotherList()
            #expect(model.asksBeforeClosing)
        }
        model.requestClose()
        #expect(model.confirmsDiscard == importsAnother)
        #expect(model.isClosed != importsAnother)
    }

    @Test func aSourceThatWouldReplaceAChangedReviewAsksFirst() async throws {
        try await seed()
        let model = await reviewing("Cluck Old Hen")
        model.review?.setTitle("Edited", row: "row-0")
        model.back()

        model.text = "Sally Goodin"
        await model.continueFromPaste()
        #expect(model.confirmsDiscard)
        #expect(model.page == .paste)
        #expect(model.review?.rows.map(\.tune.title) == ["Edited"])

        model.discard()
        #expect(model.isClosed == false)
        #expect(model.page == .review)
        #expect(model.review?.rows.map(\.tune.title) == ["Sally Goodin"])
    }

    /// One change to a review, beside a title.
    enum ReviewChoice: CaseIterable { case status, list, listName, sameName, tunings }

    @Test(arguments: ReviewChoice.allCases)
    func aChoiceInTheReviewIsNotLostInSilence(choice: ReviewChoice) async throws {
        try await seed(titles: ["Cluck Old Hen"], instruments: ["violin", "mandolin"])
        let model = await reviewing("Cluck Old Hen (AEAE)")
        let review = try #require(model.review)
        #expect(review.isEdited == false)
        switch choice {
        case .status: review.setStatusForAll("known")
        case .list: review.listKey = .new
        case .listName: review.listName = "Fall jam"
        case .sameName: review.answer(.keepBoth, row: "row-0")
        case .tunings: review.answerTunings(.dontImport)
        }
        model.back()
        model.text = "Sally Goodin"
        await model.continueFromPaste()
        #expect(model.confirmsDiscard)
    }

    @Test func aReadThatEndsBehindTheQuestionWaitsForTheAnswer() async throws {
        try await seed()
        let model = opened()
        model.choose(.paste)
        model.text = "Cluck Old Hen"
        let gate = ReadGate()
        defer { gate.open() }
        model.readList = { text in
            await gate.wait()
            return try ListReader.read(text)
        }
        let reading = Task { await model.continueFromPaste() }
        try await eventually { gate.isWaiting }

        model.requestClose()
        gate.open()
        // Long enough for an answer that does not wait to change the page.
        #expect(try await poll(timeout: .milliseconds(300)) { model.page != .paste } == false)

        model.confirmsDiscard = false
        await reading.value
        #expect(model.page == .review)
    }

    // MARK: Another list

    @Test("another list starts clean")
    func anotherListStartsClean() async throws {
        try await seed()
        let model = await reviewing("Cluck Old Hen")
        let first = try #require(model.review)
        first.listKey = .new
        first.listName = "Fall jam"
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(model.page == .done(added: 1, merged: 0))

        model.readyMainButton(after: model.mainButtonWait)
        model.importAnotherList()
        #expect(model.page == .source)
        #expect(model.canGoBack == false)
        #expect(model.text.isEmpty)
        #expect(model.review == nil)
        #expect(model.hasSomethingToLose == false)

        model.choose(.paste)
        model.text = "Sally Goodin"
        await model.continueFromPaste()
        let second = try #require(model.review)
        #expect(second.listKey == .none)
        #expect(second.lists.map(\.name) == ["Fall jam"])
    }

    enum HeldRead: CaseIterable { case list, file }

    @Test(arguments: HeldRead.allCases)
    func aLateAnswerChangesNothingAfterImportAnotherList(held: HeldRead) async throws {
        try await seed()
        let model = opened()
        let gate = ReadGate()
        defer { gate.open() }
        let ended = ReadGate()
        switch held {
        case .list:
            model.readList = { text in
                await gate.wait()
                await ended.open()
                return try ListReader.read(text)
            }
            model.choose(.paste)
            model.text = "Cluck Old Hen"
            Task { await model.continueFromPaste() }
        case .file:
            model.readFile = { _ in
                await gate.wait()
                await ended.open()
                return Data("Cluck Old Hen".utf8)
            }
            model.openFiles([root.url.appending(path: "tunes.txt")])
        }
        try await eventually { gate.isWaiting }
        #expect(model.isReading)

        model.readyMainButton(after: model.mainButtonWait)
        model.importAnotherList()
        #expect(model.isReading == false)
        gate.open()
        await ended.wait()
        #expect(try await poll(timeout: .milliseconds(300)) { model.page != .source } == false)
        #expect(model.review == nil)
        #expect(model.failure == nil)
    }

    // MARK: Add waits

    /// Every way that the review comes under a press that was not meant for its Add.
    enum WayToReview: CaseIterable {
        case continued, wentForwardAgain, closedTheQuestion, discardedForANewText
    }

    @Test(arguments: WayToReview.allCases)
    func addTakesNoPressMeantForThePageBefore(way: WayToReview) async throws {
        try await seed()
        let model = opened()
        model.choose(.paste)
        model.readyMainButton(after: model.mainButtonWait)
        model.text = "Cluck Old Hen"
        await model.continueFromPaste()
        switch way {
        case .continued: break
        case .wentForwardAgain:
            model.readyMainButton(after: model.mainButtonWait)
            model.back()
            model.readyMainButton(after: model.mainButtonWait)
            await model.continueFromPaste()
        case .closedTheQuestion:
            model.readyMainButton(after: model.mainButtonWait)
            model.requestClose()
            // The wait can end while the question still shows.
            model.readyMainButton(after: model.mainButtonWait)
            #expect(model.canAdd == false)
            model.confirmsDiscard = false
        case .discardedForANewText:
            model.review?.setIncluded(false, row: "row-0")
            model.back()
            model.text = "Sally Goodin"
            await model.continueFromPaste()
            model.readyMainButton(after: model.mainButtonWait)
            model.discard()
        }

        #expect(model.page == .review)
        // Add looks enabled while it waits, so a press meant for Continue does nothing.
        #expect(model.hasTunesToAdd)
        #expect(model.canAdd == false)
        try await model.add()
        #expect(try await storedTunes().isEmpty)

        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(try await storedTunes().count == 1)
    }

    /// Every way that the last thing Add waits for is settled, by a press that was not for Add.
    enum LastChoice: CaseIterable { case answer, tuning, title, unchecked, backFromEditTune }

    @Test(arguments: LastChoice.allCases)
    func thePressThatSettlesTheLastChoiceDoesNotAdd(last: LastChoice) async throws {
        try await seed(titles: ["Soldier's Joy"], instruments: ["violin", "mandolin"])
        let text =
            switch last {
            case .answer: "Soldier's Joy"
            case .tuning: "Cluck Old Hen (AEAE)"
            case .title, .unchecked, .backFromEditTune: "Cluck Old Hen\nRed Haired Boy"
            }
        let model = await reviewing(text)
        let review = try #require(model.review)
        if review.rows.count > 1 { review.setTitle("", row: "row-1") }
        model.readyMainButton(after: model.mainButtonWait)
        #expect(model.hasTunesToAdd == false)
        switch last {
        case .answer: review.answer(.keepBoth, row: "row-0")
        case .tuning: review.answerTunings(.instrument("violin"))
        case .title: review.setTitle("Sally Goodin", row: "row-1")
        case .unchecked: review.setIncluded(false, row: "row-1")
        case .backFromEditTune:
            model.openReviewDetail(.editTune(row: "row-1"))
            review.setTitle("Sally Goodin", row: "row-1")
            model.readyMainButton(after: model.mainButtonWait)
            #expect(model.hasTunesToAdd == false)
            model.closeReviewDetail()
        }

        #expect(model.hasTunesToAdd)
        #expect(model.canAdd == false)
        try await model.add()
        #expect(try await storedTunes().count == 1)
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add(isStrayPress: true)
        #expect(try await storedTunes().count == 1)
        try await model.add()
        #expect(try await storedTunes().count > 1)
    }

    @Test func aWaitOfThePageBeforeDoesNotReleaseAdd() async throws {
        try await seed()
        let model = opened()
        model.choose(.paste)
        let waitOfPaste = model.mainButtonWait
        model.text = "Cluck Old Hen"
        await model.continueFromPaste()
        model.readyMainButton(after: waitOfPaste)
        #expect(model.canAdd == false)
    }

    @Test func aHeldReturnPressesNothingOnANewPage() async throws {
        try await seed()
        let model = await reviewing("Cluck Old Hen")
        model.requestClose()
        model.discard(isStrayPress: true)
        #expect(model.isClosed == false)
        model.confirmsDiscard = false

        model.readyMainButton(after: model.mainButtonWait)
        try await model.add(isStrayPress: true)
        #expect(model.page == .review)
        #expect(try await storedTunes().isEmpty)
        try await model.add()

        model.importAnotherList()
        #expect(model.page == .done(added: 1, merged: 0))
        model.readyMainButton(after: model.mainButtonWait)
        model.importAnotherList(isStrayPress: true)
        #expect(model.page == .done(added: 1, merged: 0))
        model.importAnotherList()
        #expect(model.page == .source)
    }

    // MARK: Held Return

    /// What ends a hold whose key still reads as down.
    enum EndOfHold: CaseIterable { case keyUp, touch, inactiveApp }

    @Test(arguments: EndOfHold.allCases)
    func aHeldReturnStopsBlockingPresses(end: EndOfHold) async throws {
        let key = ReturnKeySource()
        key.isDown = true
        let returnKey = HeldReturnKey(isReturnDown: { key.isDown })
        let following = Task { await returnKey.follow(for: .zero) }
        try await eventually { returnKey.isHeld }

        switch end {
        case .keyUp: key.isDown = false
        case .touch, .inactiveApp: returnKey.endHold()
        }
        await following.value
        #expect(returnKey.isHeld == false)
    }

    #if os(macOS)
        enum Focus { case nothing, field, textEditor }

        @Test(
            arguments: [
                (.link, .field, false, false), (.link, .field, true, true), (.link, .nothing, false, false),
                (.reading, .nothing, true, true), (.paste, .textEditor, false, true),
                (.review, .field, false, true), (nil, .field, false, true),
            ] as [(ImportPage?, Focus, Bool, Bool)])
        func returnInTheFieldOfAPlaylistsLinkPressesContinue(
            page: ImportPage?, focus: Focus, isRepeat: Bool, isStray: Bool
        ) throws {
            let press = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: isRepeat, keyCode: 36))
            // A field that has the focus types in a text view too.
            let text = NSTextView()
            text.isFieldEditor = focus == .field
            #expect(
                HeldReturnKey.isStray(press, focused: focus == .nothing ? nil : text, on: page) == isStray)
        }
    #endif

    // MARK: Paste to Add

    @Test func addStoresWhatEachRowShows() async throws {
        try await seed(newTuneStatus: "learning")
        let model = await reviewing(
            "Cluck Old Hen (A modal)\nSally Goodin https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        let review = try #require(model.review)
        #expect(review.defaultStatus == "learning")
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()

        let stored = try await storedTunes()
        #expect(stored.map(\.tune.title) == ["Cluck Old Hen", "Sally Goodin"])
        #expect(stored.map(\.userTune.status) == ["learning", "learning"])
        #expect(stored.first?.tune.key == "A")
        #expect(stored.first?.tune.modes == ["modal"])
        // The genre for new tunes in Settings is not the list's.
        #expect(stored.map(\.tune.genre) == [nil, nil])
        let links = try await store.read { db in try RecordingLink.fetchAll(db) }
        #expect(links.map(\.tuneID) == [stored.last?.tune.id])
        #expect(links.map(\.provider) == ["youtube"])
        #expect(model.page == .done(added: 2, merged: 0))
    }

    /// The second is too long only once its characters are escaped.
    @Test(arguments: [
        "https://example.com/" + String(repeating: "a", count: Vocabulary.Limits.Link.url),
        "https://example.com/?q=" + String(repeating: "東", count: Vocabulary.Limits.Link.url / 2),
    ])
    func aLinkThatCannotBeStoredIsLeftOutAndShown(tooLong: String) async throws {
        try await seed()
        let good = "https://example.com/a"
        let opening = try await store.read { db in try ReviewSession.Opening.read(db, userID: store.userID) }
        let tune = FoundTune(title: "A", links: [FoundLink(url: tooLong), FoundLink(url: good)])
        let review = ReviewSession(
            ListRead(tunes: [tune], lineCount: 1), opening: opening, store: store, analytics: .noop)
        #expect(review.rows.first?.tune.links == [FoundLink(url: good)])
        #expect(review.rows.first?.tune.notImported == ["Link \(tooLong)"])
    }

    @Test func addTurnsOnTheInstrumentsOfTuningsAndCapos() async throws {
        try await seed(instruments: ["violin"])
        let opening = try await store.read { db in try ReviewSession.Opening.read(db, userID: store.userID) }
        let read = ListRead(
            tunes: [
                FoundTune(title: "A", tunings: ["violin": "AEAE", "mandolin": "GDGD"]),
                FoundTune(title: "B", capos: ["guitar": 2]),
                FoundTune(title: "C", tunings: ["tenor_banjo": "GDAE"]),
            ], lineCount: 3)
        let review = ReviewSession(read, opening: opening, store: store, analytics: .noop)
        review.setIncluded(false, row: "row-2")
        #expect(Set(review.newlyPlayed) == ["guitar", "mandolin"])
        _ = try await review.add()

        let settings = try #require(
            try await store.read { db in
                try UserSettings.fetchOne(db, key: settingsID(clerkUserID: store.userID))
            })
        #expect(Set(settings.instruments) == ["violin", "guitar", "mandolin"])
        let tunings = try await storedTunes().map(\.tune.tunings)
        #expect(tuningEntry(tunings[0], instrument: "mandolin").tuning == "GDGD")
        #expect(tuningEntry(tunings[1], instrument: "guitar").capo == 2)
    }

    @Test func aNewListWithNoNameTakesTheSuggestedOne() async throws {
        try await seed()
        let model = await reviewing("Cluck Old Hen")
        let review = try #require(model.review)
        let suggested = review.listName
        review.listKey = .new
        review.listName = "  "
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(try await store.read { db in try TuneList.fetchAll(db) }.map(\.name) == [suggested])
    }

    @Test func anImportWithNoCheckedTuneAddsNothing() async throws {
        try await seed()
        let model = await reviewing("Cluck Old Hen")
        model.review?.setIncluded(false, row: "row-0")
        model.readyMainButton(after: model.mainButtonWait)
        #expect(model.hasTunesToAdd == false)
        #expect(model.canAdd == false)
    }

    // MARK: Merge targets that change

    private func opening() async throws -> ReviewSession.Opening {
        try await store.read { db in try ReviewSession.Opening.read(db, userID: store.userID) }
    }

    private func delete(_ tune: Tune) async throws {
        try await store.write { writer in try writer.deleteTune(tune.id, deleteRecordings: false, at: noon) }
    }

    /// How the review learns that the tune of a chosen merge was deleted.
    enum TargetDeletion: CaseIterable {
        case onlyMatch, uncheckedThenChecked, behindThePastePage, foundByTheWrite
        /// A menu that was open before the deletion still offers the tune.
        case chosenAfterIt
    }

    @Test(arguments: TargetDeletion.allCases)
    func theFirstPressAfterAMergeTargetIsDeletedOnlySaysSo(deletion: TargetDeletion) async throws {
        try await seed(titles: ["Soldier's Joy"])
        let model = await reviewing("Soldier's Joy")
        let review = try #require(model.review)
        let target = try #require(try await storedTunes().first)
        if deletion != .chosenAfterIt { review.answer(.merge(with: target.userTune.id), row: "row-0") }
        model.readyMainButton(after: model.mainButtonWait)

        if deletion == .behindThePastePage { model.back() }
        try await delete(target.tune)
        if deletion != .foundByTheWrite { review.refresh(try await opening()) }
        switch deletion {
        case .onlyMatch, .foundByTheWrite:
            // The press that says it is not held.
            #expect(model.canAdd)
        case .behindThePastePage:
            await model.continueFromPaste()
        case .chosenAfterIt:
            review.answer(.merge(with: target.userTune.id), row: "row-0")
        case .uncheckedThenChecked:
            review.setIncluded(false, row: "row-0")
            review.setIncluded(true, row: "row-0")
        }
        model.readyMainButton(after: model.mainButtonWait)
        #expect(model.failure == nil)

        try await model.add(isStrayPress: true)
        #expect(model.failure == nil)
        await #expect(throws: CommandError.importTargetsGone(rows: ["row-0"])) { try await model.add() }
        #expect(model.page == .review)
        #expect(model.failure == ImportCopy.mergeTuneGone)

        // A change that has nothing to do with it leaves the message.
        try await seed(titles: ["Sally Goodin"])
        review.refresh(try await opening())
        #expect(model.failure == ImportCopy.mergeTuneGone)

        // Add now makes a new tune, so the second press of a double click must not reach it.
        #expect(model.canAdd == false)
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(model.page == .done(added: 1, merged: 0))
    }

    @Test func eachDeletedMergeTargetIsSaidOnce() async throws {
        try await seed(titles: ["Red Haired Boy", "Soldier's Joy"])
        let model = await reviewing("Red Haired Boy\nSoldier's Joy")
        let review = try #require(model.review)
        let targets = try await storedTunes()
        for (index, target) in targets.enumerated() {
            review.answer(.merge(with: target.userTune.id), row: "row-\(index)")
        }
        for (index, target) in targets.enumerated() {
            try await delete(target.tune)
            review.refresh(try await opening())
            model.readyMainButton(after: model.mainButtonWait)
            await #expect(throws: CommandError.importTargetsGone(rows: ["row-\(index)"])) { try await model.add() }
            // What the sheet speaks on, since the text itself stays the same.
            #expect(model.failureCount == index + 1)
        }
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(model.page == .done(added: 2, merged: 0))
    }

    /// What the person can do with a row before Add says that its merge is gone.
    enum LostMerge: CaseIterable { case unchecked, retitled, answered, answeredForAll }

    @Test(arguments: LostMerge.allCases)
    func aRowThatThePersonDealtWithIsNotSaid(lost: LostMerge) async throws {
        try await seed(titles: ["Soldier's Joy", "Soldier's Joy"])
        let model = await reviewing("Soldier's Joy\nCluck Old Hen")
        let review = try #require(model.review)
        let target = try #require(try await storedTunes().first)
        review.answer(.merge(with: target.userTune.id), row: "row-0")
        try await delete(target.tune)
        review.refresh(try await opening())
        // The other match is a question, which Add waits for.
        #expect(model.hasTunesToAdd == false)
        switch lost {
        case .unchecked: review.setIncluded(false, row: "row-0")
        case .retitled: review.setTitle("Sally Goodin", row: "row-0")
        case .answered: review.answer(.keepBoth, row: "row-0")
        case .answeredForAll: review.keepBothForAll()
        }
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(model.page == .done(added: lost == .unchecked ? 1 : 2, merged: 0))
    }

    /// A change of the catalog that leaves the chosen merge as it is.
    enum HarmlessChange: CaseIterable { case renamed, renamedJustBeforeAdd, otherMatchDeleted }

    @Test(arguments: HarmlessChange.allCases)
    func aMergeStaysWhileItsTuneExists(change: HarmlessChange) async throws {
        try await seed(titles: ["Soldier's Joy", "Soldier's Joy"])
        let model = await reviewing("Soldier's Joy")
        let review = try #require(model.review)
        let stored = try await storedTunes()
        let (target, other) = (try #require(stored.first), try #require(stored.last))
        review.answer(.merge(with: target.userTune.id), row: "row-0")
        model.readyMainButton(after: model.mainButtonWait)

        if change == .otherMatchDeleted {
            try await delete(other.tune)
        } else {
            try await store.write { writer in
                try writer.updateTune(target.tune.id, patch: TunePatch(title: .value("Red Haired Boy")), at: noon)
            }
        }
        if change != .renamedJustBeforeAdd { review.refresh(try await opening()) }
        #expect(review.questions.first?.answer == .merge(with: target.userTune.id))
        #expect(model.canAdd)
        try await model.add()
        #expect(model.page == .done(added: 0, merged: 1))
    }

    /// What happens to the list chosen for the import, and what the person does before Add.
    enum ListChange: CaseIterable {
        case deleted, foundByTheWrite, deletedWithAMergeTune, bothFoundByTheWrite
        case thenAnotherList, thenANewList
        /// A menu that was open before the deletion still offers the list.
        case thenTheDeletedList
        case renamed

        var isSeenBeforeAdd: Bool { self != .foundByTheWrite && self != .bothFoundByTheWrite }
        var deletesTheMergeTune: Bool { self == .deletedWithAMergeTune || self == .bothFoundByTheWrite }

        /// What each press of Add says before one adds the tunes.
        var said: [String] {
            switch self {
            case .deleted, .foundByTheWrite, .thenTheDeletedList: [ImportCopy.listGone]
            case .deletedWithAMergeTune, .bothFoundByTheWrite: [ImportCopy.mergeTuneGone, ImportCopy.listGone]
            case .thenAnotherList, .thenANewList, .renamed: []
            }
        }

        /// The name of the list that takes the tune.
        var list: String? {
            switch self {
            case .thenAnotherList: "Other"
            case .thenANewList: "New"
            case .renamed: "Renamed"
            default: nil
            }
        }
    }

    @Test(arguments: ListChange.allCases)
    func aDeletedListIsSaidUnlessThePersonChoosesAgain(change: ListChange) async throws {
        try await seed(titles: ["Soldier's Joy"])
        let (chosen, other) = try await store.write { writer in
            (try writer.createList("Chosen", at: noon), try writer.createList("Other", at: noon))
        }
        let model = await reviewing("Soldier's Joy")
        let review = try #require(model.review)
        let target = try #require(try await storedTunes().first)
        review.answer(change.deletesTheMergeTune ? .merge(with: target.userTune.id) : .keepBoth, row: "row-0")
        review.listKey = .existing(chosen)

        try await store.write { writer in
            if change == .renamed {
                try writer.renameList(chosen, name: "Renamed", at: noon)
            } else {
                try writer.deleteList(chosen, at: noon)
            }
            if change.deletesTheMergeTune {
                try writer.deleteTune(target.tune.id, deleteRecordings: false, at: noon)
            }
        }
        if change.isSeenBeforeAdd { review.refresh(try await opening()) }
        switch change {
        case .thenAnotherList: review.listKey = .existing(other)
        case .thenTheDeletedList: review.listKey = .existing(chosen)
        case .thenANewList:
            review.listKey = .new
            review.listName = "New"
        default: break
        }

        for text in change.said {
            model.readyMainButton(after: model.mainButtonWait)
            let failures = model.failureCount
            try await model.add(isStrayPress: true)
            #expect(model.failureCount == failures)
            await #expect(throws: CommandError.self) { try await model.add() }
            #expect(model.failure == text)
            #expect(review.listKey == .none)
            #expect(model.canAdd == false)
            #expect(
                try await storedTunes().count { $0.userTune.deletedAt == nil } == (change.deletesTheMergeTune ? 0 : 1))
        }
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()
        #expect(model.page == .done(added: 1, merged: 0))
        let lists = try await store.read { db in
            let listIDs = try ListItem.fetchAll(db).map(\.listID)
            return try TuneList.fetchAll(db).filter { listIDs.contains($0.id) }.map(\.name)
        }
        #expect(lists == (change.list.map { [$0] } ?? []))
    }

    @Test func anotherReadIsAnotherReviewWithNoTuneOpen() async throws {
        try await seed()
        let model = await reviewing("Cluck Old Hen")
        let first = try #require(model.review?.id)
        model.openReviewDetail(.editTune(row: "row-0"))
        model.closeReviewDetail()
        model.back()
        await model.continueFromPaste()
        #expect(model.review?.id == first)

        model.back()
        model.text = "Sally Goodin"
        await model.continueFromPaste()
        #expect(model.page == .review)
        #expect(model.review?.rows.map(\.key) == ["row-0"])
        #expect(model.review?.id != first)
    }

    @Test func backThenContinueKeepsTheReviewOfTheSameText() async throws {
        try await seed(instruments: ["violin", "mandolin"])
        let sink = RecordingAnalyticsSink()
        let model = await reviewing("Cluck Old Hen\nRed Haired Boy\nRed Haired Boy (AEAE)", analytics: sink.client)
        model.review?.setTitle("Soldier's Joy", row: "row-0")
        model.review?.answer(.keepBoth, row: "row-2")
        model.review?.answerTunings(.dontImport)
        // A page of the review that was open is still ahead of it.
        model.openReviewDetail(.setForAll)
        model.closeReviewDetail()
        #expect(model.page == .review)

        model.back()
        #expect(model.page == .paste)
        try await seed(titles: ["Soldier's Joy"], instruments: ["violin", "mandolin"])
        await model.continueFromPaste()

        let review = try #require(model.review)
        #expect(model.page == .review)
        #expect(review.rows.map(\.tune.title) == ["Soldier's Joy", "Red Haired Boy", "Red Haired Boy"])
        // The catalog is read again, so a tune added since is asked about.
        #expect(review.questions.map(\.row) == ["row-0", "row-2"])
        #expect(review.questions.map(\.answer) == [nil, .keepBoth])
        #expect(review.answers.looseTunings == .dontImport)
        #expect(review.leftToChoose == 1)
        #expect(sink.captures.count(where: { $0.name == "import_reviewed" }) == 1)
    }

    @Test func aSecondContinueWhileTheFirstReadsDoesNothing() async throws {
        try await seed()
        let sink = RecordingAnalyticsSink()
        let model = opened(analytics: sink.client)
        model.choose(.paste)
        model.text = "Cluck Old Hen"

        async let first: Void = model.continueFromPaste()
        async let second: Void = model.continueFromPaste()
        _ = await (first, second)

        #expect(sink.captures.count(where: { $0.name == "import_reviewed" }) == 1)
        #expect(model.page == .review)
        #expect(model.isReading == false)
    }

    @Test func aNewListTakesTheTunesAndReportsEveryStep() async throws {
        try await seed(titles: ["Soldier's Joy"])
        let sink = RecordingAnalyticsSink()
        let model = opened(analytics: sink.client, entry: .emptyCatalog)
        model.choose(.paste)
        model.text = "Soldier's Joy\nCluck Old Hen\nRed Haired Boy"
        await model.continueFromPaste()
        let review = try #require(model.review)
        review.setIncluded(false, row: "row-2")
        review.answer(.keepBoth, row: "row-0")
        review.listKey = .new
        review.listName = "Fall jam"
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()

        let lists = try await store.read { db in try TuneList.fetchAll(db) }
        #expect(lists.map(\.name) == ["Fall jam"])
        let listID = try #require(lists.first?.id)
        try #require(
            sink.captures.map(\.name) == [
                "import_started", "import_source_chosen", "import_reviewed", "list_created", "import_completed",
            ])
        #expect(sink.captures[0].properties == ["entry": .string("empty_catalog")])
        #expect(
            sink.captures[2].properties == [
                "import_source": .string("paste"), "reader": .string("plain"),
                "count_bucket": .string(Bucket.count(3)), "duplicate_bucket": .string(Bucket.count(1)),
                "has_warnings": .bool(false),
            ])
        #expect(sink.captures[3].properties == ["list_id": .string(listID), "count_bucket": .string(Bucket.count(2))])
        #expect(
            sink.captures[4].properties == [
                "import_source": .string("paste"), "reader": .string("plain"),
                "count_bucket": .string(Bucket.count(2)), "merged_bucket": .string(Bucket.count(0)),
                "skipped_bucket": .string(Bucket.count(1)), "list": .string("new"),
            ])
    }

    @Test(arguments: [false, true])
    func anExistingListTakesTheTunes(isOnListAlready: Bool) async throws {
        try await seed(titles: ["Cluck Old Hen"])
        let held = try #require(try await storedTunes().first).userTune.id
        let listID = try await store.write { writer in
            let listID = try writer.createList("Jam", at: noon)
            if isOnListAlready { try writer.addTunesToList(listID: listID, userTuneIDs: [held], at: noon) }
            return listID
        }
        let sink = RecordingAnalyticsSink()
        let model = await reviewing("Cluck Old Hen", analytics: sink.client)
        model.review?.answer(.merge(with: held), row: "row-0")
        model.review?.listKey = .existing(listID)
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()

        #expect(sink.captures.map(\.name).contains("tunes_added_to_list") == !isOnListAlready)
        #expect(sink.captures.last?.name == "import_completed")
        #expect(sink.captures.last?.properties["list"] == .string("existing"))
    }

    @Test func aNewListCountsATuneOfTwoRowsOnce() async throws {
        try await seed(titles: ["Cluck Old Hen"])
        let held = try #require(try await storedTunes().first).userTune.id
        let sink = RecordingAnalyticsSink()
        // One tune fewer than rows is another bucket.
        let others = (1...8).map { "Tune \($0)" }
        let model = await reviewing(
            (["Cluck Old Hen", "Cluck Old Hen"] + others).joined(separator: "\n"), analytics: sink.client)
        let review = try #require(model.review)
        for row in ["row-0", "row-1"] { review.answer(.merge(with: held), row: row) }
        review.listKey = .new
        review.listName = "Fall jam"
        model.readyMainButton(after: model.mainButtonWait)
        try await model.add()

        #expect(model.page == .done(added: 8, merged: 2))
        let created = try #require(sink.captures.first { $0.name == "list_created" })
        #expect(created.properties["count_bucket"] == .string(Bucket.count(9)))
    }

    // MARK: Files

    nonisolated static let pagesOfFiles: [(names: [String], opened: OpenedFiles.Page)] = [
        (["tunes.txt"], .file),
        (["TUNES.TXT"], .file),
        (["tunes.csv"], .file),
        (["tunes.tsv"], .file),
        (["tunes.xlsx"], .file),
        (["page.heic", "page.JPG"], .photos),
        (["a.csv", "b.csv"], .tooMany),
        (["page.jpg", "a.txt"], .tooMany),
        (["a.txt", "b.pdf"], .unknownKind("pdf")),
        (["tunes"], .unknownKind(nil)),
    ]

    @Test(arguments: pagesOfFiles)
    func theKindOfFileDecidesThePage(names: [String], opened: OpenedFiles.Page) {
        #expect(OpenedFiles(names.map { .url(URL(filePath: "/\($0)")) }).page == opened)
    }

    /// The photos lead to their review over the page of their read, which the lookup of links replaces.
    @Test(arguments: [false, true])
    func aLookupBeforeAReviewLeavesNoPageBehind(comesFromReading: Bool) {
        var history = ImportPageHistory()
        history.open(.photos)
        history.open(.review)
        history.goBack()
        if comesFromReading { history.openBeforeNext(.reading) }
        history.openBeforeNext(.reading)
        #expect(history.next == .review)
        #expect(history.previous == .photos)
        history.goForward()
        #expect(history.current == .review)
        #expect(history.previous == .photos)
    }

    /// What another app gives when the person drags something out of it.
    enum DraggedThing: CaseIterable { case photo, imageOnAPage, imageFile, textFile, link }

    /// Photos gives an image with no file of its own, and a browser one with its web address.
    @Test(arguments: DraggedThing.allCases)
    func aDroppedImageIsAPhotoAndAFileStaysAFile(thing: DraggedThing) async throws {
        let pixels = try #require(
            CGContext(
                data: nil, width: 4, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?
                .makeImage())
        let jpeg = try PageImage.make(from: pixels).jpeg
        let file = root.url.appending(path: thing == .textFile ? "tunes.txt" : "page.jpg")
        try jpeg.write(to: file)
        let provider =
            switch thing {
            case .photo: NSItemProvider()
            case .imageFile, .textFile: NSItemProvider(object: file as NSURL)
            case .link, .imageOnAPage:
                NSItemProvider(object: try #require(NSURL(string: "https://tracks.example/a.jpg")))
            }
        if [.photo, .imageOnAPage, .imageFile].contains(thing) {
            provider.registerDataRepresentation(for: .jpeg) { give in
                give(jpeg, nil)
                return nil
            }
        }
        let item = try await withCheckedThrowingContinuation { result in
            _ = provider.loadTransferable(type: DroppedItem.self) { result.resume(with: $0) }
        }
        #expect(item.isOpenable == (thing != .link))
        switch item {
        case .image(let photo):
            #expect([.photo, .imageOnAPage].contains(thing))
            // The file that it came in is gone by now.
            #expect(try await photo.load().width == 4)
        case .url(let url):
            #expect([.imageFile, .textFile, .link].contains(thing))
            #expect(url.isFileURL == false || url.lastPathComponent == file.lastPathComponent)
        }
        guard thing == .photo else { return }
        #expect(OpenedFiles([item, .url(URL(filePath: "/page.png"))]).page == .photos)
        #expect(OpenedFiles([item, .url(URL(filePath: "/tunes.csv"))]).page == .tooMany)
        #expect(OpenedFiles([item, .url(URL(filePath: "/tunes.pdf"))]).page == .unknownKind("pdf"))
    }

    @Test func aFileOpensItsPageFromAnyPage() async throws {
        try await seed()
        let model = await reviewing("Cluck Old Hen")
        model.openFiles([root.url.appending(path: "tunes.pdf")])
        #expect(model.page == .review)
        #expect(model.failure == ImportCopy.unknownFileKind(fileExtension: "pdf"))

        model.openFiles([root.url.appending(path: "tunes.csv")])
        #expect(model.page == .file)
        #expect(model.failure == nil)
        #expect(model.canOpenFiles == false)
        try await eventually { !model.isReading }
        // The file is not there.
        #expect(model.failure == ImportCopy.fileNotReadable)
        model.openFiles([root.url.appending(path: "page.jpg")])
        try await eventually { model.page == .permission(.photos) }

        let offline = opened(isOffline: true)
        offline.openFiles([root.url.appending(path: "page.jpg")])
        #expect(offline.page == .source)
        #expect(offline.failure == ImportCopy.offline)
    }

    @Test(arguments: [(bytes: 10_000_000, isRead: true), (bytes: 10_000_001, isRead: false)])
    func aFileOverTheLimitIsRefused(bytes: Int, isRead: Bool) throws {
        let file = root.url.appending(path: "tunes.csv")
        try Data(count: bytes).write(to: file)
        if isRead {
            #expect(try ImportFile.read(file).count == bytes)
        } else {
            #expect(throws: ImportFile.ReadError.tooLarge) { try ImportFile.read(file) }
        }
    }

    @Test func aTextOverALimitSaysWhatToDo() async throws {
        try await seed()
        let model = opened()
        model.readList = { _ in throw ImportTextError.tooLarge }
        model.choose(.paste)
        model.text = "Typed"
        await model.continueFromPaste()
        #expect(model.failure == ImportCopy.pasteTooLarge)
        #expect(model.page == .paste)

        model.readFile = { _ in Data("Cluck Old Hen".utf8) }
        model.openFiles([root.url.appending(path: "tunes.txt")])
        try await eventually { !model.isReading }
        #expect(model.failure == ImportCopy.textFileTooLarge)
    }

    @Test func theListNameHoldsTheDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let date = Date(timeIntervalSince1970: 1_772_000_000)
        #expect(ImportCopy.listName(on: date, calendar: calendar) == "Imported 2026-02-25")
    }
}

extension OpenedFiles {
    /// The page alone, without the files.
    enum Page: Equatable, Sendable {
        case photos, file, tooMany
        case unknownKind(String?)
    }

    fileprivate var page: Page {
        switch self {
        case .photos: .photos
        case .file: .file
        case .tooMany: .tooMany
        case .unknownKind(let fileExtension): .unknownKind(fileExtension)
        }
    }
}

/// Stands in for the keyboard.
@MainActor
private final class ReturnKeySource {
    var isDown = false
}

/// Holds a read until the test opens it.
@MainActor
private final class ReadGate {
    private var held: CheckedContinuation<Void, Never>?
    private var opened = false

    var isWaiting: Bool { held != nil }

    /// Returns at once once the gate has opened, so a read that starts late never waits forever.
    func wait() async {
        guard !opened else { return }
        await withCheckedContinuation { held = $0 }
    }

    func open() {
        opened = true
        held?.resume()
        held = nil
    }
}
