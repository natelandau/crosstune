import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Synchronization
import Testing

@testable import CrosstuneCommands
@testable import CrosstuneUI

/// What the person did in an import is not lost without a question, and a read ends when they leave
/// it.
extension ImportSourcesTests {
    // MARK: Work that a new source replaces

    /// A step that replaces the opened table and its review.
    enum Replacement: CaseIterable {
        case droppedFile, droppedPhotos, anotherSource, otherText, playlist, anotherTab
    }

    /// What the person did before the step.
    enum WorkDone: CaseIterable {
        case none, column, columnNames, columnPutBack, title

        var isLost: Bool { self == .column || self == .columnNames || self == .title }
    }

    @Test(arguments: Replacement.allCases, WorkDone.allCases)
    func aStepThatReplacesWorkAsksFirst(replacement: Replacement, work: WorkDone) async throws {
        let model: ImportModel
        if replacement == .anotherTab {
            model = try await opened(isWide: true)
            try await open("two-tabs.xlsx", in: model)
            await model.chooseTab(try #require(model.workbook?.tabs.first))
        } else {
            model = try await pasted(Self.keyTable, isWide: true)
        }
        let target = try #require(model.columnChoices?.targets[1])
        #expect(target != .dontImport)
        switch work {
        case .none: break
        case .column: await model.setTarget(.dontImport, forColumn: 1)?.value
        case .columnNames: await model.setFirstRowIsColumnNames(false)?.value
        case .columnPutBack:
            await model.setTarget(.dontImport, forColumn: 1)?.value
            await model.setTarget(target, forColumn: 1)?.value
        case .title: model.review?.setTitle("Edited", row: "row-0")
        }
        let choices = try #require(model.columnChoices)
        let review = try #require(model.review)

        model.readFile = { _ in Data("Red Haired Boy".utf8) }
        switch replacement {
        case .droppedFile: model.openFiles([root.url.appending(path: "tunes.txt")])
        case .droppedPhotos:
            model.openFiles([root.url.appending(path: "tunes.jpg")])
            // The stored answer about AI is read first.
            try await eventually { !model.isReading }
        case .anotherSource:
            model.back()
            model.back()
            model.choose(.file)
        case .otherText, .playlist:
            model.back()
            model.text =
                replacement == .playlist ? "https://music.apple.com/us/playlist/jam/pl.abc123" : "Red Haired Boy"
            await model.pressContinue()
        case .anotherTab:
            model.back()
            await model.chooseTab(try #require(model.workbook?.tabs[1]))
        }

        #expect(model.confirmsDiscard == work.isLost)
        if work.isLost {
            #expect(model.columnChoices == choices)
            #expect(model.review === review)
            model.discard()
        }
        try await eventually { model.review !== review && !model.isReading }
        #expect(model.columnChoices != choices)
    }

    /// Continue makes a new review from changed columns.
    @Test func continueAsksBeforeItReplacesAnEditedReview() async throws {
        let model = try await pasted(Self.keyTable, isWide: false)
        await model.pressContinue()
        let earlier = try #require(model.review)
        earlier.setTitle("Edited", row: "row-0")
        model.back()
        await model.setTarget(.dontImport, forColumn: 1)?.value

        // A window that gets wide shows the review of these columns, but not in place of an edited one.
        await model.setShowsColumnsOnReview(true)
        #expect(model.page == .columns)
        #expect(model.review === earlier)

        await model.pressContinue()
        #expect(model.confirmsDiscard)
        #expect(model.review === earlier)
        model.discard()
        #expect(model.page == .review)
        #expect(model.review?.rows.map(\.tune.title) == ["Sally Ann", "Cluck Old Hen"])
    }

    // MARK: Changed columns

    /// How a read of changed columns can end.
    enum ColumnsReadEnd: CaseIterable {
        case changed, changedBack, failed
    }

    /// The tunes that Add would write are new, or the person has not seen that they stayed.
    @Test(arguments: ColumnsReadEnd.allCases)
    func addWaitsAgainAfterAChangedColumn(end: ColumnsReadEnd) async throws {
        let model = try await pasted(Self.keyTable, isWide: true)
        model.readyMainButton(after: model.mainButtonWait)
        #expect(model.canAdd)

        if end == .failed { try store.close() }
        let read = model.setTarget(.dontImport, forColumn: 1)
        // A long read outlasts the wait that its start began.
        model.readyMainButton(after: model.mainButtonWait)
        if end == .changedBack { model.setTarget(.key, forColumn: 1) }
        await read?.value

        #expect(model.isReading == false)
        #expect(model.hasTunesToAdd)
        #expect(model.canAdd == false)
        model.readyMainButton(after: model.mainButtonWait)
        #expect(model.canAdd)
    }

    /// A way out of the page while a changed column is read.
    enum WayOut: CaseIterable {
        case back, close
    }

    /// The read can take seconds, and its end would keep the change.
    @Test(arguments: WayOut.allCases, [false, true])
    func leavingDuringTheReadOfAChangedColumnAsksFirst(wayOut: WayOut, isLeaving: Bool) async throws {
        let model = try await pasted(Self.keyTable, isWide: false)
        let read = model.setTarget(.dontImport, forColumn: 1)
        switch wayOut {
        case .back: model.back()
        case .close: model.requestClose()
        }
        #expect(model.confirmsDiscard)
        #expect(model.page == .columns)

        if isLeaving { model.discard() } else { model.confirmsDiscard = false }
        #expect(model.isReading != isLeaving)
        await read?.value
        #expect(model.isClosed == (isLeaving && wayOut == .close))
        #expect(model.page == (isLeaving && wayOut == .back ? .paste : .columns))
        if !isLeaving { #expect(model.columns?.choices.targets[1] == .dontImport) }

        // With no read of a changed column, nothing is lost and nothing is asked.
        if !isLeaving, wayOut == .back {
            model.back()
            #expect(model.page == .paste)
        }
    }

    @Test func aWindowThatGetsNarrowDuringTheQuestionStillLeadsToAColumnThatWaits() async throws {
        let model = try await pasted(Self.keyTable, isWide: true)
        model.review?.setTitle("Edited", row: "row-0")
        await model.setTarget(.dontImport, forColumn: 0)?.value
        #expect(model.confirmsDiscard)
        await model.setShowsColumnsOnReview(false)
        model.discard()
        #expect(model.leftToChoose == 1)
        #expect(model.page == .columns)
    }

    // MARK: Reads that the person leaves

    /// A read that ends only when it is cancelled.
    enum LongRead: CaseIterable {
        case file, list, links
    }

    @Test(.timeLimit(.minutes(1)), arguments: LongRead.allCases, [false, true])
    func leavingEndsTheReadItself(read: LongRead, isClosing: Bool) async throws {
        let model = try await opened(isWide: true)
        let (events, event) = AsyncStream.makeStream(of: String.self)
        let waitForCancel: @Sendable () async throws -> Void = {
            event.yield("started")
            defer { event.yield("ended") }
            try await Task.sleep(for: .seconds(3600))
        }
        model.readFile = { _ in
            if read == .file { try await waitForCancel() }
            return Data("https://tracks.example/a".utf8)
        }
        if read == .list {
            model.readList = { text in
                try await waitForCancel()
                return try ListReader.read(text)
            }
        }
        model.lookUpLink = { url in
            try await waitForCancel()
            return unresolvedLink(url)
        }

        model.openFiles([root.url.appending(path: "links.txt")])
        var received = events.makeAsyncIterator()
        #expect(await received.next() == "started")
        let start = ContinuousClock.now
        if isClosing { model.sheetDidClose(platformCoversSheets: true) } else { model.back() }
        #expect(await received.next() == "ended")
        // The lookups end by themselves after 30 seconds with no answer.
        #expect(ContinuousClock.now - start < .seconds(25))
        #expect(model.isReading == false)
        #expect(model.failure == nil)
    }

    private struct Refused: Error {}

    /// The last part of a read can end with a result, or with an error about the file, after a cancel.
    @Test(arguments: [false, true])
    func aCancelledReadGivesNeitherAResultNorAnErrorOfTheFile(throwsError: Bool) async {
        await #expect(throws: CancellationError.self) {
            try await Task {
                try await ImportParser().run {
                    withUnsafeCurrentTask { $0?.cancel() }
                    if throwsError { throw Refused() }
                }
            }.value
        }
    }

    /// The access to a dropped file can end while the person reads the question.
    @Test func aDroppedFileIsReadBeforeTheQuestion() async throws {
        let file = root.url.appending(path: "tunes.txt")
        try Data("Red Haired Boy".utf8).write(to: file)
        let model = try await pasted("Sally Ann", isWide: false)
        model.review?.setTitle("Edited", row: "row-0")
        let isRead = Mutex(false)
        model.readFile = { url in
            defer { isRead.withLock { $0 = true } }
            return try ImportFile.read(url)
        }
        model.openFiles([file])
        #expect(model.confirmsDiscard)
        try await eventually { isRead.withLock { $0 } }
        try FileManager.default.removeItem(at: file)

        model.discard()
        try await eventually { model.page == .review }
        #expect(model.review?.rows.map(\.tune.title) == ["Red Haired Boy"])
    }

    /// Access to a file from the picker is a limited resource.
    @Test(arguments: [(true, true), (true, false), (false, true)])
    func accessToAFileIsClosedOnce(isGiven: Bool, isReadable: Bool) async throws {
        let calls = Mutex<[String]>([])
        let access = ImportFile.Access {
            _ in
            calls.withLock { $0.append("open") }
            return isGiven
        } close: { _ in
            calls.withLock { $0.append("close") }
        }
        let bytes = ImportFile.bytes(of: root.url.appending(path: "tunes.txt"), access: access) { _ in
            calls.withLock { $0.append("read") }
            if !isReadable { throw Refused() }
            return Data("Sally Ann".utf8)
        }
        _ = await bytes.result
        #expect(calls.withLock { $0 } == ["open", "read"] + (isGiven ? ["close"] : []))
    }
}
