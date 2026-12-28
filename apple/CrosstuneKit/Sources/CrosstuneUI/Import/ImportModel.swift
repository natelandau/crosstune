import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneStore
import Foundation
import Observation
import os

/// One opening of the import sheet: which page shows, what the person gave so far, and the
/// question before it is lost. ``ReviewSession`` holds the tunes once a source gave some.
@MainActor
@Observable
public final class ImportModel {
    private var history = ImportPageHistory()
    /// The pasted text, or the text of an opened `.txt` file.
    public var text = ""
    /// The tunes to check, once a source gave some.
    public private(set) var review: ReviewSession?
    /// True while a file or a text is read. Leaving the page stops the read.
    public private(set) var isReading = false
    public private(set) var isAdding = false
    /// Why the last try failed, until the next one.
    public private(set) var failure: String? {
        didSet { if failure != nil { failureCount += 1 } }
    }
    /// How many tries have failed, to speak each failure once, also the same one again.
    private(set) var failureCount = 0
    /// True once the sheet should close.
    public private(set) var isClosed = false

    /// Whether the discard question shows.
    public var confirmsDiscard = false {
        didSet {
            guard confirmsDiscard != oldValue else { return }
            holdMainButton()
            guard !confirmsDiscard else { return }
            let waiting = questionWaiters
            questionWaiters = []
            for waiter in waiting { waiter.resume() }
        }
    }

    /// Whether the button that Return presses takes a press. A press meant for the page before, or
    /// for a question that has just closed, would land on it, so each of those makes it wait.
    public private(set) var isMainButtonReady = false
    /// Changes each time the wait of ``isMainButtonReady`` starts again.
    public private(set) var mainButtonWait = 0

    private let store: CrosstuneStore
    private let analytics: AnalyticsClient
    private let entry: ImportEntry
    private let isOfflineNow: @MainActor () -> Bool
    private let hasImportService: @MainActor () -> Bool
    /// Reads a file's bytes, off the main actor. A test can hold a read open.
    var readFile: @Sendable (URL) async throws -> Data = { try ImportFile.read($0) }
    /// Reads a text into tunes, off the main actor. A test can hold a read open.
    var readList: @Sendable (String) async throws -> ListRead = { try ListReader.read($0) }

    private var hasReportedOpening = false
    /// The text as it came from a file, so a failure can say that the file is too large.
    private var fileText: String?
    /// Counts the page changes, so the late answer of a read that the person left is dropped.
    private var pageChanges = 0
    private var cancelRead: (() -> Void)?
    /// What the person asked for when the discard question showed.
    private var stepAfterDiscard: (() -> Void)?
    /// The reads that ended while the discard question shows.
    private var questionWaiters: [CheckedContinuation<Void, Never>] = []
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "import")

    public init(
        store: CrosstuneStore, analytics: AnalyticsClient, entry: ImportEntry,
        isOffline: @escaping @MainActor () -> Bool, hasImportService: @escaping @MainActor () -> Bool
    ) {
        self.store = store
        self.analytics = analytics
        self.entry = entry
        isOfflineNow = isOffline
        self.hasImportService = hasImportService
    }

    /// Reports the opening, once.
    public func reportOpening() {
        guard !hasReportedOpening else { return }
        hasReportedOpening = true
        analytics.send(.importStarted(entry: entry))
    }

    // MARK: Pages

    public var page: ImportPage { history.current }
    public var canGoBack: Bool { history.canGoBack }

    /// Why some sources cannot be chosen now, or nil when all can.
    public var sourcesNote: String? {
        if isOfflineNow() { return ImportCopy.offline }
        if canChoose(.photos) { return nil }
        return canChoose(.playlistLink) ? ImportCopy.photosUnavailable : ImportCopy.photosAndLinksUnavailable
    }

    public func canChoose(_ source: ImportSource) -> Bool {
        if source.needsConnection, isOfflineNow() { return false }
        return !source.needsImportService || hasImportService()
    }

    /// Opens a page over the review.
    public func openReviewDetail(_ detail: ImportPage) {
        guard page == .review, detail.isReviewDetail, !isAdding else { return }
        changePage { $0.open(detail) }
    }

    /// Goes back to the review from a page over it. The system's own Back can call it once more after
    /// the page has closed, which does nothing.
    public func closeReviewDetail() {
        guard page.isReviewDetail else { return }
        back()
    }

    /// Opens a source's page, with what the person did there before when it is the page ahead.
    public func choose(_ source: ImportSource) {
        guard canChoose(source), !isAdding else { return }
        if history.isAhead(source.page) {
            changePage { $0.goForward() }
        } else {
            replaceReview { $0.changePage { $0.open(source.page) } }
        }
    }

    public func back() {
        guard !isAdding else { return }
        changePage { $0.goBack() }
    }

    /// Starts a new import at the first page. Nothing of the last one stays. `isStrayPress` as in
    /// ``add(isStrayPress:)``.
    public func importAnotherList(isStrayPress: Bool = false) {
        guard !isStrayPress, isMainButtonReady, !isAdding else { return }
        clearText()
        changePage { $0 = ImportPageHistory() }
    }

    private func clearText() {
        text = ""
        fileText = nil
    }

    private func changePage(_ change: (inout ImportPageHistory) -> Void) {
        stopReading()
        change(&history)
        if !history.contains(.review) { review = nil }
        failure = nil
        holdMainButton()
    }

    /// Opens a source's page as the first choice of the import, whatever page shows.
    private func startOver(at page: ImportPage) {
        changePage {
            $0 = ImportPageHistory()
            $0.open(page)
        }
    }

    private func stopReading() {
        pageChanges += 1
        cancelRead?()
        cancelRead = nil
        isReading = false
    }

    // MARK: Closing

    /// Whether closing would lose something that the person gave.
    public var hasSomethingToLose: Bool { hasText || review != nil }

    /// Closes the sheet, after a question when there is something to lose.
    public func requestClose() {
        guard !isAdding else { return }
        askDiscard(when: hasSomethingToLose) { model in
            model.stopReading()
            model.isClosed = true
        }
    }

    /// Answers the discard question with Discard. `isStrayPress` as in ``add(isStrayPress:)``.
    public func discard(isStrayPress: Bool = false) {
        guard !isStrayPress else { return }
        let step = stepAfterDiscard
        stepAfterDiscard = nil
        confirmsDiscard = false
        step?()
    }

    private func askDiscard(when isNeeded: Bool, then step: @escaping @MainActor (ImportModel) -> Void) {
        guard isNeeded else {
            step(self)
            return
        }
        guard !confirmsDiscard else { return }
        stepAfterDiscard = { [weak self] in self.map(step) }
        confirmsDiscard = true
    }

    /// Runs a step that replaces the review, after a question when the person changed it.
    /// `replacesText` says that the step replaces the text too, so typed text needs the question.
    private func replaceReview(
        replacesText: Bool = false, _ step: @escaping @MainActor (ImportModel) -> Void
    ) {
        let losesText = replacesText && hasText && text != fileText
        askDiscard(when: losesText || review?.isEdited == true, then: step)
    }

    // MARK: Main button

    private func holdMainButton() {
        isMainButtonReady = false
        mainButtonWait += 1
    }

    /// Lets the main button take presses. Call it once the page has shown long enough that a press
    /// is meant for it, with the ``mainButtonWait`` that has ended.
    public func readyMainButton(after wait: Int) {
        guard wait == mainButtonWait, !confirmsDiscard else { return }
        isMainButtonReady = true
    }

    // MARK: Reading

    /// Blocks a second read at once, and names the page that the read is for.
    private func startReading() -> Int {
        isReading = true
        failure = nil
        return pageChanges
    }

    /// Runs `work` off the main actor, for the page that ``startReading()`` named. Gives nil when the
    /// person left that page before it ended. A result that comes while the discard question shows
    /// waits for the answer, so the page never changes behind the question.
    private func read<Value: Sendable>(
        for page: Int, _ work: @escaping @Sendable () async throws -> Value
    ) async -> Result<Value, any Error>? {
        guard page == pageChanges else { return nil }
        let task = Task.detached(operation: work)
        cancelRead = { task.cancel() }
        let result = await task.result
        while confirmsDiscard {
            await withCheckedContinuation { questionWaiters.append($0) }
        }
        guard page == pageChanges else { return nil }
        isReading = false
        cancelRead = nil
        return result
    }

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Whether the paste page holds a text to go on with.
    public var hasTextToReview: Bool { page == .paste && hasText }

    public var canContinue: Bool { hasTextToReview && !isReading }

    /// Reads the text into the review. The same text as the last time keeps that review, with the
    /// person's changes, and checks only its names against the catalog again.
    public func continueFromPaste() async {
        guard canContinue else { return }
        let text = text
        let basis = ImportBasis.text(text)
        let isReviewAhead = history.isAhead(.review, from: basis)
        let (store, readList) = (store, readList)
        let result = await read(for: startReading()) {
            let list = isReviewAhead ? nil : try await readList(text)
            let opening = try await store.read { db in try ReviewSession.Opening.read(db, userID: store.userID) }
            return (list: list, opening: opening)
        }
        switch result {
        case nil: return
        case .failure(ImportTextError.tooLarge):
            failure = text == fileText ? ImportCopy.textFileTooLarge : ImportCopy.pasteTooLarge
        case .failure(let error): report(error)
        case .success(let read):
            guard let list = read.list else {
                review?.refresh(read.opening)
                changePage { $0.goForward() }
                return
            }
            replaceReview { $0.openReview(of: list, opening: read.opening, from: basis) }
        }
    }

    private func openReview(of list: ListRead, opening: ReviewSession.Opening, from basis: ImportBasis) {
        let review = ReviewSession(list, opening: opening, store: store, analytics: analytics)
        // The press that settled the last choice must not reach Add too.
        review.onReadyToAdd = { [weak self] in self?.holdMainButton() }
        self.review = review
        changePage { $0.open(.review, from: basis) }
        review.reportReviewed()
    }

    // MARK: Files

    /// Whether files can be taken now: a read, a write, or a question in progress comes first.
    public var canOpenFiles: Bool { !isReading && !isAdding && !confirmsDiscard }

    /// Takes dropped or picked files, and opens the page for their kind.
    public func openFiles(_ urls: [URL]) {
        guard canOpenFiles, !urls.isEmpty else { return }
        switch OpenedFiles(urls) {
        case .refused(let reason): failure = reason
        case .photos:
            guard canChoose(.photos) else {
                failure = sourcesNote
                return
            }
            replaceReview { $0.startOver(at: .photos) }
        case .table: replaceReview { $0.startOver(at: .file) }
        case .textFile(let url):
            replaceReview(replacesText: true) { model in
                model.startOver(at: .paste)
                let page = model.startReading()
                Task { await model.readText(of: url, for: page) }
            }
        }
    }

    /// Replaces the text with the file's.
    private func readText(of url: URL, for page: Int) async {
        let readFile = readFile
        let result = await read(for: page) {
            // A file from the picker is outside the app's sandbox until access is asked for.
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try await readFile(url)
            try Task.checkCancellation()
            return ImportText.decode(data)
        }
        switch result {
        case nil: return
        case .failure(let error): report(error)
        case .success(let read):
            text = read
            fileText = read
        }
    }

    /// Shows why something failed. The log names only the kind of error, since a file error's own
    /// description holds the file's name.
    public func report(_ error: any Error) {
        let kind = error as NSError
        Self.logger.warning("The import failed: \(kind.domain, privacy: .public) \(kind.code)")
        failure = failureMessage(error)
    }

    // MARK: Adding

    /// Whether the review holds tunes to add and all that Add needs.
    public var hasTunesToAdd: Bool { page == .review && review?.isReadyToAdd == true }

    public var canAdd: Bool { hasTunesToAdd && isMainButtonReady && !isAdding && !confirmsDiscard }

    public var addLabel: String {
        ImportCopy.writeTunes(added: review?.addCount ?? 0, merged: review?.mergeCount ?? 0)
    }

    /// Adds and merges the checked tunes, then says how many. It does nothing until ``canAdd`` is
    /// true.
    ///
    /// `isStrayPress` says that the press was not meant for this button, such as a key held down since
    /// before the page or the question showed.
    public func add(isStrayPress: Bool = false) async throws {
        guard !isStrayPress, canAdd, let review else { return }
        isAdding = true
        failure = nil
        defer { isAdding = false }
        do {
            let result = try await review.add()
            clearText()
            changePage { $0 = ImportPageHistory(from: .done(added: result.added, merged: result.merged)) }
        } catch CommandError.importTargetsGone(let rows) {
            Self.logger.warning("The import failed: the tunes that \(rows.count) rows merge into are gone")
            failure = ImportCopy.mergeTuneGone
            // Add can now do something else, such as add a tune in place of the merge.
            holdMainButton()
            throw CommandError.importTargetsGone(rows: rows)
        } catch CommandError.listNotFound {
            Self.logger.warning("The import failed: the chosen list is gone")
            failure = ImportCopy.listGone
            // Add now puts the tunes on no list.
            holdMainButton()
            throw CommandError.listNotFound
        } catch let error as ReviewSession.ReviewChanged {
            // The review shows the new question itself.
            holdMainButton()
            throw error
        } catch {
            report(error)
            throw error
        }
    }
}
