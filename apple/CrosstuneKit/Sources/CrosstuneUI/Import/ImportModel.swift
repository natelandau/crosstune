import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneStore
import CrosstuneSync
import Foundation
import Observation
import os

/// One opening of the import sheet: which page shows, what the person gave so far, and the
/// question before it is lost. ``ReviewSession`` holds the tunes once a source gave some.
@MainActor
@Observable
public final class ImportModel {
    private(set) var history = ImportPageHistory()
    /// Where the person chose to import from, for the reports. A playlist's link that they pasted as a
    /// text chooses the playlist.
    @ObservationIgnored var chosenSource: ImportSourceKind?
    /// The pasted text.
    public var text = ""
    /// The texts that AI reads now. A read that was sent finishes also after Back, since it is paid
    /// for. Each gives why no answer came, or nil when one did.
    @ObservationIgnored var textReads: [TextKey: Task<ImportReadFailure?, Never>] = [:]
    /// What AI found in each text of this import, in memory only and until the sheet closes, so no text
    /// is paid for twice.
    @ObservationIgnored var textAnswers: [TextKey: TextAnswer] = [:]
    /// The texts that the person does not want AI to read, until the sheet closes.
    @ObservationIgnored var declinedTexts: Set<DeclinedTextKey> = []
    /// The photos that waited when the person said Not Now, until they allow photos or the sheet closes.
    @ObservationIgnored var declinedPhotos: Set<PhotoPage.ID> = []
    /// The answer about AI for the last press that sends or waits for each text.
    @ObservationIgnored var textChecks: [TextKey: AnswerCheck] = [:]
    /// The yes about AI that is on its way to the store, for as long as Not Now can take it back.
    var yesBeingStored: Task<AIAnswers.Yes, any Error>?
    /// The text whose read the page on show waits for.
    @ObservationIgnored var awaitedText: TextKey?
    /// The link to a playlist that the person gave.
    var playlist = ""
    /// What was read of a playlist that was not read to its end. It stays after Back, for the same link.
    var playlistRead: PlaylistRead?
    /// Why the read of the playlist stopped, on the page that shows the read.
    var playlistStopNote: String?
    /// How far the lookup of a list's links has come, while it runs.
    private(set) var linkProgress: LinkLookupProgress?
    /// The opened file or Google Sheet while the person chooses one of its tabs.
    private(set) var workbook: FoundWorkbook?
    /// The table that the review is made from, with the choices of its columns. The page of the
    /// columns and the review both show it, so a window that changes size keeps the choices.
    private(set) var columns: ReadTable?
    /// The choices that the opened table came with, before the person changed any.
    private var firstChoices: ColumnChoices?
    /// The choices that ``columns`` gets once the table is read again.
    private var pendingChoices: ColumnChoices?
    /// Whether the window is large enough to choose the columns over the tunes of the review.
    private var showsColumnsOnReview = false
    /// The tunes to check, once a source gave some.
    public private(set) var review: ReviewSession?
    /// True while a file or a text is read. Leaving the page stops the read.
    public private(set) var isReading = false
    public private(set) var isAdding = false
    /// Why the last try failed, until the next one.
    public internal(set) var failure: String? {
        didSet { if failure != nil { failureCount += 1 } }
    }
    /// How many tries have failed, to speak each failure once, also the same one again.
    private(set) var failureCount = 0
    /// True once the sheet should close.
    public private(set) var isClosed = false
    /// Whether the person closed the sheet to see the plans, which show once it is gone.
    private(set) var opensPlanAfterClose = false

    /// The photos of a list, and what AI found on them.
    let photos: PhotoPages
    /// The photos and texts that AI reads now.
    let sentReads = SentReads()
    /// How many AI reads are left.
    let reads = AIReads()
    /// Whether the plan of the open catalog is Premium, or nil while that is not known.
    @ObservationIgnored var hasPremium: Bool?
    /// Whether ``askOnceMoreForPremium()`` can still ask for the plan of now.
    @ObservationIgnored var canAskOnceMore = false
    /// Why photos could not be read, since the person last sent some. Each reason is reported once.
    @ObservationIgnored var reportedPhotoFailures: Set<ImportReadFailure> = []
    /// The photos whose tunes were reviewed together, for each review that was reported.
    @ObservationIgnored private var reviewedPhotos: Set<[PhotoPage.ID]> = []
    /// The lists whose review was reported since the last import.
    @ObservationIgnored private(set) var reviewedLists: Set<ReviewedList> = []

    /// What makes two reviews of a text or a table the same one to the person.
    struct ReviewedList: Hashable {
        let list: ListIdentity
        let source: ImportSourceKind
        let reader: ImportReader
    }

    /// The text, the file, or the Google Sheet that the person opened last.
    @ObservationIgnored private var openedList: ListIdentity?

    /// The camera or the photo library, while it shows or should show.
    var requestedPicker: PhotoPicker?
    /// What the page that asks about AI goes on with.
    var permissionPurpose: AIPermission.Purpose?
    /// What ``ImportPage/reading`` shows the progress of.
    private(set) var readingKind = ReadingKind.links

    enum ReadingKind { case links, photos, text, playlist }

    /// Whether the discard question shows.
    public var confirmsDiscard = false {
        didSet {
            guard confirmsDiscard != oldValue else { return }
            holdMainButton()
            guard !confirmsDiscard else { return }
            // The question can be about a changed column, which then stays as it was.
            if !isReading { pendingChoices = nil }
            let waiting = questionWaiters
            questionWaiters = []
            for waiter in waiting { waiter.resume() }
            guard stepAfterKeeping != nil else { return }
            // The system can close the question before it runs the action of Discard.
            Task {
                let step = stepAfterKeeping
                stepAfterKeeping = nil
                step?()
            }
        }
    }

    /// Whether the button that Return presses takes a press. A press meant for the page before, or
    /// for a question that has just closed, would land on it, so each of those makes it wait.
    public private(set) var isMainButtonReady = false
    /// Changes each time the wait of ``isMainButtonReady`` starts again.
    public private(set) var mainButtonWait = 0

    let store: CrosstuneStore
    let analytics: AnalyticsClient
    private let entry: ImportEntry
    let isOfflineNow: @MainActor () -> Bool
    /// Nil when nothing can be read through the API, such as while the account loads.
    let importService: @MainActor () -> (any ImportService)?
    /// Whether the account that this import opened for is still the one that is open.
    let isAccountOpen: @MainActor () -> Bool
    /// Reads a file's bytes, off the main actor. A test can hold a read open.
    var readFile: @Sendable (URL) async throws -> Data = { try ImportFile.read($0) }
    /// Reads a text into tunes, off the main actor. A test can hold a read open.
    var readList: @Sendable (String) async throws -> ListRead = { text in
        try await ImportParser.shared.run { try ListReader.read(text) }
    }
    /// What the app signs in to Google as. A build without one offers no Google Sheets.
    let googleClientID: String?
    /// Lets the person choose a sheet at Google, and reads it. A test gives its own answers.
    var pickSheet: @Sendable (_ clientID: String?, @escaping GoogleSheets.SignIn) async throws -> GoogleSheet? = {
        try await GoogleSheets(clientID: $0, signIn: $1)?.pick()
    }
    let parser = ImportParser.shared
    /// Syncs the account, and says whether the server's answers of now are stored here. Nil without an
    /// account, whose answers are on this device alone.
    let syncAnswers: (@Sendable () async -> Bool)?
    /// Waits out the time that a press gives the sync. A test ends it by hand.
    var sleep: Sleeper = liveSleeper
    /// Asks a link's service for its title, on this device. A test gives its own answers.
    var lookUpLink: @Sendable (String) async throws -> ResolvedLink = { try await LinkLookup().lookUp($0) }

    /// What services answered for the links of this import, also for a link that they do not know. In
    /// memory only and until the sheet closes, so no link that got an answer is asked for twice.
    @ObservationIgnored private var answeredLinks: [String: ResolvedLink] = [:]
    private var hasReportedOpening = false
    /// Reads the table again after a change of its columns.
    private var columnsRead: Task<Void, Never>?
    /// Counts the page changes, so the late answer of a read that the person left is dropped.
    private(set) var pageChanges = 0
    private var cancelRead: (() -> Void)?
    /// What the person asked for when the discard question showed.
    private var stepAfterDiscard: (() -> Void)?
    /// What the discard question goes on with when the person keeps the import.
    private var stepAfterKeeping: (() -> Void)?
    /// The reads that ended while the discard question shows.
    private var questionWaiters: [CheckedContinuation<Void, Never>] = []

    public init(
        store: CrosstuneStore, analytics: AnalyticsClient, entry: ImportEntry, googleClientID: String? = nil,
        isOffline: @escaping @MainActor () -> Bool, isAccountOpen: @escaping @MainActor () -> Bool = { true },
        syncAnswers: (@Sendable () async -> Bool)? = nil,
        importService: @escaping @MainActor () -> (any ImportService)?
    ) {
        self.syncAnswers = syncAnswers
        self.store = store
        self.analytics = analytics
        self.entry = entry
        self.googleClientID = googleClientID
        isOfflineNow = isOffline
        self.isAccountOpen = isAccountOpen
        self.importService = importService
        photos = PhotoPages(sentReads: sentReads)
        sentReads.appWillGoOn = { [weak self] in
            guard let self else { return }
            photos.answerCheck?.forgetSync()
            for check in textChecks.values { check.forgetSync() }
        }
        photos.didStartRead = { [reads] in reads.readDidStart(.photos) }
        photos.didEndRead = { [reads] isUsed in reads.readDidEnd(.photos, isUsed: isUsed) }
        photos.didFinishWithoutRun = { [weak self] in
            guard let self else { return }
            reads.startLoad(from: self.importService())
            // Continue shows now, under a press that was not meant for it.
            if showsPhotoReading { holdMainButton() }
        }
    }

    /// Reports the opening, and tries again to take back a yes about AI that is still stored. Both once.
    public func didOpen() {
        guard !hasReportedOpening else { return }
        hasReportedOpening = true
        AIAnswers.of(store).retryTakeBack(in: store)
        analytics.send(.importStarted(entry: entry))
    }

    // MARK: Pages

    public var page: ImportPage { history.current }
    public var canGoBack: Bool { history.canGoBack }

    /// Why some sources cannot be chosen now, or nil when all can.
    public var sourcesNote: String? { connectionNote ?? photosNote }

    /// Why nothing can be read through the API now, or nil when it can.
    var connectionNote: String? {
        if isOfflineNow() { return ImportCopy.offline }
        return importService() == nil ? ImportCopy.photosAndLinksUnavailable : nil
    }

    /// The limit that stops photos from being read now, or nil when none does.
    var photosNote: String? {
        reads.limitOnPhotos.flatMap { ImportCopy.limitOnPhotos($0, allowance: reads.allowance) }
    }

    /// ``failure``, for the top of the page. Nil while the page's own note says the same.
    var failureOverPage: String? {
        let note: String? =
            switch page {
            case .source: sourcesNote
            case .photos: photosNote
            case .link: playlistNote
            case .sheets: sheetsNote
            default: nil
            }
        return failure == note ? nil : failure
    }

    public func canChoose(_ source: ImportSource) -> Bool {
        if source == .photos, !photos.pages.isEmpty { return true }
        // Nothing more is read for these.
        if hasTunesAhead(from: source) { return true }
        if source == .googleSheets, !hasGoogleSheets { return false }
        if source.needsConnection, isOfflineNow() { return false }
        guard source.needsImportService else { return true }
        return importService() != nil && (source != .photos || reads.limitOnPhotos == nil)
    }

    /// Whether the person can go on to tunes that were read from `source` already.
    private func hasTunesAhead(from source: ImportSource) -> Bool {
        if source == .playlistLink, playlistRead?.tunes.isEmpty == false { return true }
        return history.next == source.page && (review != nil || columns != nil || workbook != nil)
    }

    /// Opens a page over the review.
    ///
    /// Not while a changed column is read, which would lose the change.
    public func openReviewDetail(_ detail: ImportPage) {
        guard page == .review, detail.isReviewDetail, !isAdding, !isReading else { return }
        changePage { $0.open(detail) }
    }

    /// Goes back to the review from a page over it. The system's own Back can call it once more after
    /// the page has closed, which does nothing.
    public func closeReviewDetail() {
        guard page.isReviewDetail else { return }
        back()
    }

    /// Opens a source's page, with what the person did there before when it is the page ahead. Photos
    /// open with `picker`, once the person has allowed AI to read them.
    public func choose(_ source: ImportSource, with picker: PhotoPicker? = nil) {
        guard canChoose(source), !isAdding else { return }
        if source == .photos {
            openPhotos(with: picker)
        } else if history.next == source.page {
            chooseSource(source.kind)
            changePage { $0.goForward() }
        } else {
            replaceImport { model in
                model.chooseSource(source.kind)
                model.changePage { $0.open(source.page) }
            }
        }
    }

    /// Goes back one page, and stops a read that runs. A changed column that is still read would lose
    /// its change, and dropped photos that wait for an answer would be lost, so then a question comes
    /// first.
    ///
    /// From the review of photos of which some have no answer, it leads to the page that shows those. From
    /// the review of a part of a playlist, it leads to where the person can read the rest.
    public func back() {
        guard !isAdding else { return }
        askDiscard(when: pendingChoices != nil || !photosBehindQuestion.isEmpty) { model in
            if model.page == .review, model.history.previous == .photos, !model.photos.isAllRead {
                return model.showReading(of: .photos) { $0.goBack(toNew: .reading) }
            }
            if model.reviewsPartOfPlaylist {
                return model.showStoppedPlaylist { $0.goBack(toNew: .reading) }
            }
            model.changePage { [showsColumnsOnReview = model.showsColumnsOnReview] history in
                history.goBack()
                // The review shows them, so Back leads to where they came from.
                if showsColumnsOnReview, history.current == .columns { history.goBack() }
            }
        }
    }

    /// Opens the page that Back left, with the person's edits, and checks its names against the
    /// catalog again. `basis` is what the page could be made from now with no change. Before a review it
    /// looks up the links that got no answer, such as those of a list that was read offline.
    func goForward(from basis: ImportBasis? = nil) async {
        guard let next = history.next else { return }
        let opening: ReviewSession.Opening
        let untitled = next == .review ? review?.untitledTunes ?? [] : []
        if hasLinksToLookUp(of: untitled) {
            showReading(of: .links) { $0.openBeforeNext(.reading) }
            guard let result = await lookUpLinks(of: untitled, for: startLookup(of: untitled)) else { return }
            review?.nameUntitledTunes(result.0)
            opening = result.1
        } else {
            guard let result = await readOpening(for: startReading()) else { return }
            // A lookup that the person left can have got some answers.
            review?.nameUntitledTunes(nameByLinks(untitled, answeredLinks))
            opening = result
        }
        review?.refresh(opening)
        changePage {
            $0.goForward()
            if let basis { $0.remakeCurrent(from: basis) }
        }
        showColumnsOnReview(opening: opening)
    }

    /// Starts a new import at the first page. A text, a link, or photos that the person gave and did not
    /// import stay. `isStrayPress` as in ``add(isStrayPress:)``.
    public func importAnotherList(isStrayPress: Bool = false) {
        guard takesMainButtonPress(isStray: isStrayPress), !isAdding else { return }
        chosenSource = nil
        changePage { $0 = ImportPageHistory() }
    }

    func changePage(_ change: (inout ImportPageHistory) -> Void) {
        stopReading()
        requestedPicker = nil
        permissionPurpose = nil
        change(&history)
        if !history.contains(.review) { review = nil }
        if !history.contains(.columns) { columns = nil }
        if !history.contains(.tab) { workbook = nil }
        failure = nil
        holdMainButton()
        reportReviewed()
        askOnceMoreForPremium()
    }

    var isDone: Bool { if case .done = page { true } else { false } }

    /// Reports the review once it shows and no column is left to choose. Photos, a text, and a table can
    /// lead to a new review of the same tunes, which is not reported again.
    private func reportReviewed() {
        guard page == .review, columnsLeftToChoose == 0, let review, !review.isReportSettled else { return }
        let isNew: Bool
        switch history.currentBasis {
        case .photos(_, let withTunes): isNew = reviewedPhotos.insert(withTunes).inserted
        case .playlist, .partOfPlaylist: isNew = true
        default:
            var list = openedList
            if case .tab(let tab) = history.basis(of: .columns) { list = list?.withTab(tab) }
            isNew =
                list.map {
                    reviewedLists.insert(ReviewedList(list: $0, source: review.source, reader: review.reader)).inserted
                } ?? true
        }
        review.settleReport(isNew: isNew)
    }

    /// Opens a source's page as the first choice of the import, whatever page shows.
    func startOver(at page: ImportPage) {
        changePage {
            $0 = ImportPageHistory()
            $0.open(page)
        }
    }

    /// Opens the page that shows how far a read has come, in place of any page ahead.
    func openReading(of kind: ReadingKind) { showReading(of: kind) { $0.open(.reading) } }

    /// Changes to a page of the history that shows a read of `kind`.
    func showReading(of kind: ReadingKind, _ change: (inout ImportPageHistory) -> Void) {
        readingKind = kind
        changePage(change)
    }

    /// Stops what the page that shows reads. Photos and texts that were sent finish.
    func stopReading() {
        // A read counts as soon as it is sent.
        if photos.isReading || !textReads.isEmpty { reads.startLoad(from: importService()) }
        if let awaitedText { textChecks[awaitedText]?.cancel() }
        awaitedText = nil
        photos.stopReading()
        pageChanges += 1
        cancelRead?()
        cancelRead = nil
        yesBeingStored = nil
        isReading = false
        pendingChoices = nil
        linkProgress = nil
        playlistStopNote = nil
    }

    // MARK: Closing

    /// Whether closing would lose something that the person gave.
    public var hasSomethingToLose: Bool {
        hasText || !playlist.isEmpty || !photos.pages.isEmpty || !photosBehindQuestion.isEmpty || isReadingText
            || hasTextReadToLose || review != nil || columns != nil || workbook != nil
    }

    /// Whether closing asks first. The last page says that the import is done, so nothing is asked there,
    /// also when the person gave something to another source.
    var asksBeforeClosing: Bool { !isDone && hasSomethingToLose }

    /// Closes the sheet, after a question when ``asksBeforeClosing`` says so.
    public func requestClose() {
        guard !isAdding else { return }
        askDiscard(when: asksBeforeClosing) { $0.close() }
    }

    /// Closes the sheet as ``requestClose()`` does, to show the plans once it is gone.
    func requestPremium() {
        guard !isAdding else { return }
        askDiscard(when: asksBeforeClosing) { model in
            model.opensPlanAfterClose = true
            model.close()
        }
    }

    /// Closes the import, with no question, once the account that it opened for is no longer open. Its
    /// tunes have no catalog to go to then.
    func closeIfAccountClosed() {
        guard !isAccountOpen(), !isClosed else { return }
        close()
    }

    private func close() {
        letGo()
        isClosed = true
    }

    /// Stops a read, and lets the photos and the texts that were sent go. When the account is no longer
    /// open, everything else goes too, so nothing that its person gave can reach the next one.
    private func letGo() {
        stopReading()
        photos.clear()
        dropTextReads()
        sentReads.drop()
        answeredLinks = [:]
        guard !isAccountOpen() else { return }
        stepAfterDiscard = nil
        stepAfterKeeping = nil
        confirmsDiscard = false
        text = ""
        playlist = ""
        playlistRead = nil
        openedList = nil
        firstChoices = nil
        reviewedLists = []
        reviewedPhotos = []
        changePage { $0 = ImportPageHistory() }
    }

    /// Whether the camera, the photo library, or Google's window can cover the sheet now. A sheet that
    /// is covered whole disappears as one that closed does. Only the choice of a Google Sheet reads on
    /// its page.
    var canBeCovered: Bool { requestedPicker != nil || (page == .sheets && isReading) }

    /// Stops a read and lets the photos go once the sheet is gone, however it closed. A sheet that is
    /// only covered loses nothing, unless its account is no longer open: its sheet is then gone too.
    /// `platformCoversSheets` says whether another window can cover a whole sheet on this platform.
    func sheetDidClose(platformCoversSheets: Bool) {
        if platformCoversSheets, canBeCovered, isAccountOpen() { return }
        letGo()
    }

    /// Answers the discard question with Discard. `isStrayPress` as in ``add(isStrayPress:)``.
    public func discard(isStrayPress: Bool = false) {
        guard !isStrayPress else { return }
        let step = stepAfterDiscard
        stepAfterDiscard = nil
        stepAfterKeeping = nil
        confirmsDiscard = false
        step?()
    }

    private func askDiscard(
        when isNeeded: Bool, then step: @escaping @MainActor (ImportModel) -> Void,
        otherwise keep: (@MainActor (ImportModel) -> Void)? = nil
    ) {
        guard isNeeded else {
            step(self)
            return
        }
        guard !confirmsDiscard else { return }
        stepAfterDiscard = { [weak self] in self.map(step) }
        stepAfterKeeping = keep.map { keep in { [weak self] in self.map(keep) } }
        confirmsDiscard = true
    }

    /// Whether the person changed the review, or chose any column of the opened table.
    var hasEdits: Bool { review?.isEdited == true || (columns != nil && columnChoices != firstChoices) }

    /// Runs a step that replaces the opened table and the review, after a question when the person
    /// changed one of them, or when dropped photos still wait for an answer. Every such step goes
    /// through here. `keep` runs when the person answers the question with Cancel.
    func replaceImport(
        _ step: @escaping @MainActor (ImportModel) -> Void, otherwise keep: (@MainActor (ImportModel) -> Void)? = nil
    ) {
        askDiscard(when: asksBeforeReplacing, then: step, otherwise: keep)
    }

    private var asksBeforeReplacing: Bool { hasEdits || !photosBehindQuestion.isEmpty }

    // MARK: Main button

    func holdMainButton() {
        isMainButtonReady = false
        mainButtonWait += 1
    }

    /// Whether a press is meant for the main button of the page that shows. Every main button asks this
    /// first. `isStray` as in ``add(isStrayPress:)``.
    func takesMainButtonPress(isStray: Bool = false) -> Bool { !isStray && isMainButtonReady && !confirmsDiscard }

    /// Lets the main button take presses. Call it once the page has shown long enough that a press
    /// is meant for it, with the ``mainButtonWait`` that has ended.
    public func readyMainButton(after wait: Int) {
        guard wait == mainButtonWait, !confirmsDiscard else { return }
        isMainButtonReady = true
    }

    // MARK: Reading

    /// Blocks a second read at once, and names the page that the read is for.
    func startReading() -> Int {
        isReading = true
        failure = nil
        return pageChanges
    }

    /// Runs `work` off the main actor, for the page that ``startReading()`` named. Gives nil when the
    /// person left that page before it ended. A result that comes while the discard question shows
    /// waits for the answer, so the page never changes behind the question.
    func read<Value: Sendable>(
        for page: Int, _ work: @escaping @Sendable () async throws -> Value
    ) async -> Result<Value, any Error>? {
        guard page == pageChanges else { return nil }
        let task = Task.detached(operation: work)
        cancelRead = { task.cancel() }
        let result = await task.result
        await waitForDiscardAnswer()
        guard page == pageChanges else { return nil }
        isReading = false
        cancelRead = nil
        return result
    }

    /// Returns once no discard question shows, and says whether one did.
    @discardableResult
    func waitForDiscardAnswer() async -> Bool {
        guard confirmsDiscard else { return false }
        while confirmsDiscard {
            await withCheckedContinuation { questionWaiters.append($0) }
        }
        return true
    }

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Whether the page has a Continue button. A file, a Google Sheet, and a tab open their next page
    /// themselves, so the pages of the first two have one only to go forward again after Back. Photos
    /// open the review themselves too, unless a page has no tunes to show.
    public var showsContinue: Bool {
        switch page {
        case .paste, .link, .columns, .photos: true
        case .file, .sheets: history.next != nil
        case .reading: isReadyToContinue
        default: false
        }
    }

    /// Whether the page holds all that Continue needs.
    public var isReadyToContinue: Bool {
        switch page {
        case .paste: hasText
        case .link: canReadPlaylist || history.isNext(from: .playlist(playlistAddress))
        case .columns: columns != nil && columnsLeftToChoose == 0 && pendingChoices == nil
        case .file, .sheets: history.next != nil
        case .photos: !photos.pages.isEmpty && !photos.isPreparing
        case .reading: showsPhotoReading && !photos.isReading && !photos.tunes.isEmpty
        default: false
        }
    }

    public var canContinue: Bool { isReadyToContinue && !isReading && takesMainButtonPress() }

    /// Goes on to the next page. It does nothing until ``canContinue`` is true. `isStrayPress` as in
    /// ``add(isStrayPress:)``.
    public func continueToNextPage(isStrayPress: Bool = false) async {
        guard takesMainButtonPress(isStray: isStrayPress) else { return }
        guard canContinue else {
            // Return on a keyboard presses it also while it is off.
            if page == .link { reportRefusedPlaylist() }
            return
        }
        askOnceMoreForPremium()
        switch page {
        case .paste: await continueFromPaste()
        case .link: await continueFromLink()
        case .columns: await continueFromColumns()
        case .photos: await continueFromPhotos()
        case .reading: await goOnToPhotoReview()
        default: await goForward()
        }
    }

    /// Reads the text and opens the page for what it holds. The same text as the last time opens the
    /// page that Back left, with the person's changes, unless AI may read it now and could not before.
    public func continueFromPaste() async {
        guard page == .paste, isReadyToContinue, !isReading else { return }
        let text = text
        let basis = ImportBasis.text(text)
        guard !history.isNext(from: basis) || review?.untidyText?.canTryAgain == true else {
            chooseSource(history.next == .link ? .playlist : .paste)
            return await goForward()
        }
        guard playlistLink(in: text) == nil else {
            replaceImport { model in
                model.chooseSource(.playlist)
                model.playlist = text.trimmingCharacters(in: .whitespacesAndNewlines)
                model.changePage { $0.open(.link, from: basis) }
            }
            return
        }
        let (store, parser, readList) = (store, parser, readList)
        let result = await read(for: startReading()) {
            let opening = try await ReviewSession.Opening.read(from: store)
            let found = try await FoundData.inText(
                text, played: opening.played, parser: parser, readList: readList)
            return (found, opening)
        }
        switch result {
        case nil: return
        case .failure(let error):
            chooseSource(.paste)
            logFailure(error)
            failure = error is ImportTextError ? ImportCopy.pasteTooLarge : failureMessage(error)
            reportReadFailure(readFailure(error))
        case .success(let (found, opening)):
            await openText(found, .text(TextKey(text)), opening: opening, from: basis) { model in
                model.chooseSource(.paste)
            }
        }
    }

    /// Goes on with what a pasted text or a file gave. A list that the device likely read badly goes to
    /// AI, after the question when it must be asked. `willOpen` runs once nothing keeps the page from
    /// opening.
    private func openText(
        _ found: FoundData, _ identity: ListIdentity, opening: ReviewSession.Opening, from basis: ImportBasis?,
        isFile: Bool = false, willOpen: @escaping @MainActor (ImportModel) -> Void = { _ in }
    ) async {
        guard case .list(let list, let text?) = found else {
            return replaceImport { model in
                willOpen(model)
                model.open(found, identity, opening: opening, from: basis)
            }
        }
        // Discard is then the press that starts the read, and the question before it can show for long.
        // Without an account there is no sync to wait for.
        let checksAfterDiscard = asksBeforeReplacing && syncAnswers != nil
        guard let isAllowed = await prepareToRead(text, checksAnswer: !checksAfterDiscard) else { return }
        // The review that Back left is of the same text.
        let isReviewed = basis.map(history.isNext) == true
        if isReviewed, case .device = reader(of: text, isAllowed: isAllowed) { return await goForward() }
        let untidy = AIPermission.UntidyText(text: text, list: list, isFile: isFile)
        let open: @MainActor (ImportModel, Bool) -> Void = { model, isAllowed in
            willOpen(model)
            model.openedList = identity
            switch model.reader(of: text, isAllowed: isAllowed) {
            case .device(let reason): model.openDeviceReading(of: untidy, because: reason, opening: opening)
            case .askFirst: model.askToRead(untidy)
            case .ai: model.readWithAI(untidy)
            }
        }
        replaceImport { model in
            guard checksAfterDiscard, let check = model.checkToRead(text) else { return open(model, isAllowed) }
            let page = model.startReading()
            Task {
                guard let result = await model.read(for: page, { await check.isAllowed() }) else { return }
                open(model, (try? result.get()) == true)
            }
        } otherwise: { model in
            // Continue would only ask again, and never lead back to the person's edits.
            if isReviewed { Task { await model.goForward() } }
        }
    }

    /// Reads what a review needs from the store, or gives nil when the person left the page or the
    /// read failed.
    func readOpening(for page: Int) async -> ReviewSession.Opening? {
        let store = store
        switch await read(for: page, { try await ReviewSession.Opening.read(from: store) }) {
        case nil: return nil
        case .success(let opening): return opening
        case .failure(let error):
            report(error)
            return nil
        }
    }

    /// Goes on with what a source gave: a list to the review, a table to its columns, and a file
    /// with several tabs to those. The links of a list that name its tunes are looked up first.
    func open(
        _ found: FoundData, _ identity: ListIdentity, opening: ReviewSession.Opening, from basis: ImportBasis?
    ) {
        openedList = identity
        switch found {
        case .list(let read, _):
            open(read, by: read.reader, opening: opening, from: basis)
        case .table(let table): openColumns(table, opening: opening, from: basis)
        case .workbook(let workbook):
            self.workbook = workbook
            changePage { $0.open(.tab, from: basis) }
        }
    }

    /// Opens the review of a list, after its links are looked up. A link that could not be looked up
    /// leaves its tune with no title, which the review asks for.
    func open(
        _ list: ListRead, by reader: ImportReader, untidyText: UntidyTextResult? = nil,
        opening: ReviewSession.Opening, from basis: ImportBasis?
    ) {
        let openNamed = { [self] (tunes: [FoundTune], opening: ReviewSession.Opening) in
            let named = ListRead(tunes: tunes, lineCount: list.lineCount)
            openReview(makeReview(of: named, by: reader, untidyText: untidyText, opening: opening), from: basis)
        }
        guard hasLinksToLookUp(of: list.tunes) else {
            return openNamed(nameByLinks(list.tunes, answeredLinks), opening)
        }
        openReading(of: .links)
        let page = startLookup(of: list.tunes)
        Task {
            guard let (tunes, opening) = await lookUpLinks(of: list.tunes, for: page) else { return }
            openNamed(tunes, opening)
        }
    }

    /// Whether a lookup can still name some of the tunes now.
    private func hasLinksToLookUp(of tunes: [FoundTune]) -> Bool {
        !isOfflineNow() && !linksToLookUp(tunes, answered: answeredLinks).isEmpty
    }

    /// Shows how many links there are to look up, and names the page as ``startReading()`` does.
    private func startLookup(of tunes: [FoundTune]) -> Int {
        linkProgress = LinkLookupProgress(done: 0, total: linksToLookUp(tunes, answered: answeredLinks).count)
        return startReading()
    }

    /// Names the tunes that hold only links, and reads what their review needs from the store. Gives nil
    /// when the person left the page or that read failed.
    private func lookUpLinks(
        of tunes: [FoundTune], for page: Int
    ) async -> ([FoundTune], ReviewSession.Opening)? {
        let (store, lookUpLink, answeredLinks) = (store, lookUpLink, answeredLinks)
        let showProgress: @Sendable (LinkLookupProgress) async -> Void = { [weak self] progress in
            await self?.showLinkProgress(progress, for: page)
        }
        let lookUp: @Sendable (String) async throws -> ResolvedLink = { [weak self] url in
            let link = try await lookUpLink(url)
            await self?.keepAnswer(link, for: url)
            return link
        }
        let result = await read(for: page) {
            let named = try await resolveLinks(
                tunes, answered: answeredLinks, lookUp: lookUp, onProgress: showProgress)
            return (named, try await ReviewSession.Opening.read(from: store))
        }
        switch result {
        case nil: return nil
        case .failure(let error):
            readFailed(error)
            return nil
        case .success(let named): return named
        }
    }

    /// Keeps an answer also when the person leaves the lookup before its end. One that comes after that
    /// can belong to an import that is over.
    private func keepAnswer(_ link: ResolvedLink, for url: String) {
        guard !Task.isCancelled else { return }
        answeredLinks[url] = link
    }

    private func showLinkProgress(_ progress: LinkLookupProgress, for page: Int) {
        guard page == pageChanges else { return }
        linkProgress = progress
    }

    func makeReview(
        of read: ListRead, by reader: ImportReader, unreadCount: Int = 0, playlist: ReviewedPlaylist? = nil,
        untidyText: UntidyTextResult? = nil, opening: ReviewSession.Opening
    ) -> ReviewSession {
        let review = ReviewSession(
            read, unreadCount: unreadCount, source: chosenSource ?? .paste, reader: reader,
            isPasted: history.contains(.paste) && playlist == nil, playlist: playlist, untidyText: untidyText,
            opening: opening, store: store, analytics: analytics)
        // The press that settled the last choice must not reach Add too.
        review.onReadyToAdd = { [weak self] in self?.holdMainButton() }
        return review
    }

    func openReview(_ review: ReviewSession, from basis: ImportBasis?) {
        self.review = review
        changePage { $0.open(.review, from: basis) }
    }

    // MARK: Tabs

    /// Opens one tab of the file. The same tab as the last time opens the page that Back left.
    func chooseTab(_ tab: FoundWorkbook.Tab) async {
        guard page == .tab, !tab.isBlank, !isReading, !confirmsDiscard else { return }
        let basis = ImportBasis.tab(tab.id)
        guard !history.isNext(from: basis) else { return await goForward() }
        let (store, parser) = (store, parser)
        let result = await read(for: startReading()) {
            let opening = try await ReviewSession.Opening.read(from: store)
            return (try await parser.run { try ReadTable(tab.found, played: opening.played) }, opening)
        }
        switch result {
        case nil: return
        case .failure(let error): readFailed(error)
        case .success(let (table, opening)):
            replaceImport { $0.openColumns(table, opening: opening, from: basis) }
        }
    }

    // MARK: Columns

    private func openColumns(_ table: ReadTable, opening: ReviewSession.Opening, from basis: ImportBasis?) {
        changePage { $0.open(.columns, from: basis) }
        columns = table
        firstChoices = table.choices
        showColumnsOnReview(opening: opening)
    }

    /// The choices of the columns as the person made them last, which can be ahead of the tunes for
    /// as long as the table is read.
    var columnChoices: ColumnChoices? { pendingChoices ?? columns?.choices }

    /// How many columns of the table wait for an answer.
    var columnsLeftToChoose: Int { columns?.choices.leftToChoose ?? 0 }

    /// Opens the review of the table. The same columns as the last time keep that review, with the
    /// person's changes.
    private func continueFromColumns() async {
        guard let columns else { return }
        guard !history.isNext(from: .columns(columns.choices)) else { return await goForward() }
        guard let opening = await readOpening(for: startReading()) else { return }
        askDiscard(when: review?.hasWorkOnRows == true) { $0.openReviewOfColumns(opening: opening) }
    }

    private func openReviewOfColumns(opening: ReviewSession.Opening) {
        guard let columns else { return }
        let next = makeReview(of: columns, opening: opening)
        // A review that is still ahead is of the same table.
        if let review { next.continueWork(of: review) }
        openReview(next, from: .columns(columns.choices))
    }

    private func makeReview(of table: ReadTable, opening: ReviewSession.Opening) -> ReviewSession {
        makeReview(
            of: ListRead(tunes: table.tunes, lineCount: 0), by: .table, unreadCount: table.unreadCount,
            opening: opening)
    }

    /// Goes from the page of the columns to the review, in a window that shows them there. An edited
    /// review of other columns stays ahead, and Continue asks before it is replaced.
    private func showColumnsOnReview(opening: ReviewSession.Opening) {
        guard showsColumnsOnReview, page == .columns, let columns else { return }
        if history.isNext(from: .columns(columns.choices)) {
            changePage { $0.goForward() }
        } else if review?.hasWorkOnRows != true {
            openReviewOfColumns(opening: opening)
        }
    }

    /// Says whether the window has room for the columns over the tunes of the review. Call it when
    /// the sheet opens and each time that changes.
    public func setShowsColumnsOnReview(_ showsColumns: Bool) async {
        guard showsColumns != showsColumnsOnReview else { return }
        showsColumnsOnReview = showsColumns
        // A column that the person has just changed is not lost.
        await columnsRead?.value
        guard showsColumns == showsColumnsOnReview, !isAdding else { return }
        if showsColumns {
            guard page == .columns, !isReading, let opening = await readOpening(for: startReading()) else { return }
            review?.refresh(opening)
            showColumnsOnReview(opening: opening)
        } else {
            goBackToWaitingColumn()
        }
    }

    /// Leaves the review for the page of the columns when one of them waits. In a window that does not
    /// show them on the review, only that page can give the answer.
    private func goBackToWaitingColumn() {
        guard !showsColumnsOnReview, columnsLeftToChoose > 0, page == .review || page.isReviewDetail else { return }
        changePage { $0.goBack(to: .columns) }
    }

    /// Gives a column another target, and reads the tunes again.
    @discardableResult
    func setTarget(_ target: ColumnTarget, forColumn column: Int) -> Task<Void, Never>? {
        changeColumns { choices, _ in choices.setTarget(target, forColumn: column) }
    }

    /// Answers whether the first row of the table is its column names, and reads the tunes again.
    @discardableResult
    func setFirstRowIsColumnNames(_ isColumnNames: Bool) -> Task<Void, Never>? {
        changeColumns { choices, table in choices.setFirstRowIsColumnNames(isColumnNames, in: table) }
    }

    /// Reads the table with changed choices, off the main actor. A review that shows is made again
    /// with a new ID, so a tune that was open in it can never show or change another one.
    private func changeColumns(_ change: (inout ColumnChoices, ImportTable) -> Void) -> Task<Void, Never>? {
        guard page == .columns || page == .review, let columns, let current = columnChoices, !isAdding,
            !confirmsDiscard
        else { return nil }
        var changed = current
        change(&changed, columns.found.table)
        let choices = changed
        guard choices != current else { return nil }
        stopReading()
        // Add is ready again once no read runs, and the press on the menu must not reach it.
        holdMainButton()
        guard choices != columns.choices else { return nil }

        let page = startReading()
        pendingChoices = choices
        let (store, parser, found) = (store, parser, columns.found)
        let task = Task {
            let result = await read(for: page) {
                let table = try await parser.run { try ReadTable(found, choices: choices) }
                return (table, try await ReviewSession.Opening.read(from: store))
            }
            switch result {
            case nil: return
            case .failure(let error):
                pendingChoices = nil
                holdMainButton()
                readFailed(error)
            case .success(let (table, opening)):
                let losesWork = self.page == .review && review?.hasWorkOnRows == true
                askDiscard(when: losesWork) { $0.showColumns(table, opening: opening) }
            }
        }
        columnsRead = task
        return task
    }

    private func showColumns(_ table: ReadTable, opening: ReviewSession.Opening) {
        pendingChoices = nil
        columns = table
        holdMainButton()
        guard page == .review, let earlier = review else { return }
        let review = makeReview(of: table, opening: opening)
        review.continueWork(of: earlier)
        self.review = review
        history.remakeCurrent(from: .columns(table.choices))
        reportReviewed()
        // The window can have become narrow while the question showed.
        goBackToWaitingColumn()
    }

    // MARK: Files

    /// Whether files can be taken now: a read, a write, or a question in progress comes first.
    public var canOpenFiles: Bool { !isReading && !isAdding && !confirmsDiscard }

    /// Takes picked files as ``open(_:)`` does.
    public func openFiles(_ urls: [URL]) { open(urls.map(DroppedItem.url)) }

    /// Takes dropped files and images, and opens the page for their kind.
    func open(_ items: [DroppedItem]) {
        guard canOpenFiles, !items.isEmpty else { return }
        switch OpenedFiles(items) {
        case .tooMany:
            failure = ImportCopy.oneFileOnly
            reportReadFailure(.unreadableFile, of: .file)
        case .unknownKind(let fileExtension):
            failure = ImportCopy.unknownFileKind(fileExtension: fileExtension)
            reportReadFailure(.unreadableFile, of: .file)
        case .photos(let items): takeDroppedPhotos(items)
        case .file(let url):
            // It would stop the pages that are read.
            guard !photos.isRunning else { return }
            let bytes = ImportFile.bytes(of: url, readFile: readFile)
            replaceImport { model in
                model.chooseSource(.file)
                model.startOver(at: .file)
                let page = model.startReading()
                Task { await model.readFile(bytes, of: url, for: page) }
            } otherwise: { _ in
                bytes.cancel()
            }
        }
    }

    /// Opens the page for what the file holds, once its bytes are read.
    private func readFile(_ bytes: Task<Data, any Error>, of url: URL, for page: Int) async {
        let (store, parser, readList) = (store, parser, readList)
        let result = await read(for: page) {
            try await withTaskCancellationHandler {
                let opening = try await ReviewSession.Opening.read(from: store)
                let (found, identity) = try await ImportFile.found(
                    in: bytes, of: url, played: opening.played, parser: parser, readList: readList)
                return (found, identity, opening)
            } onCancel: {
                bytes.cancel()
            }
        }
        switch result {
        case nil: return
        case .failure(let error): readFailed(error)
        case .success(let (found, identity, opening)):
            await openText(found, identity, opening: opening, from: nil, isFile: true)
        }
    }

    /// Shows why something failed.
    public func report(_ error: any Error) {
        logFailure(error)
        failure = failureMessage(error)
    }

    func logFailure(_ error: any Error) { ImportLog.failure("The import failed", error) }

    // MARK: Adding

    /// Whether the review holds tunes to add and all that Add needs.
    public var hasTunesToAdd: Bool {
        page == .review && columnsLeftToChoose == 0 && review?.isReadyToAdd == true
    }

    /// What the review waits for: the questions about its tunes, and its columns.
    var leftToChoose: Int { (review?.leftToChoose ?? 0) + columnsLeftToChoose }

    /// Not while a changed column is read, since the tunes on screen are then the ones before it.
    public var canAdd: Bool { hasTunesToAdd && takesMainButtonPress() && !isAdding && !isReading }

    public var addLabel: String {
        ImportCopy.writeTunes(added: review?.addCount ?? 0, merged: review?.mergeCount ?? 0)
    }

    /// Adds and merges the checked tunes, then says how many. It does nothing until ``canAdd`` is
    /// true.
    ///
    /// `isStrayPress` says that the press was not meant for this button, such as a key held down since
    /// before the page or the question showed.
    public func add(isStrayPress: Bool = false) async throws {
        guard takesMainButtonPress(isStray: isStrayPress), canAdd, let review else { return }
        isAdding = true
        failure = nil
        defer { isAdding = false }
        do {
            let result = try await review.add()
            // A list or a link that the person gave and did not import stays.
            if history.contains(.link) {
                // The link can have come from the text, which still holds it.
                if text.trimmingCharacters(in: .whitespacesAndNewlines) == playlistAddress { text = "" }
                playlist = ""
                playlistRead = nil
            } else if history.contains(.paste) {
                text = ""
            }
            // Only what this import added goes. The next one can read the other photos.
            if history.contains(.photos) { photos.keepOnly(pagesNotInReview) }
            if let key = review.untidyText?.key { textAnswers[key]?.isImported = true }
            reviewedLists = []
            changePage { $0 = ImportPageHistory(from: .done(added: result.added, merged: result.merged)) }
        } catch CommandError.importTargetsGone(let rows) {
            ImportLog.logger.warning("The import failed: the tunes that \(rows.count) rows merge into are gone")
            failure = ImportCopy.mergeTuneGone
            // Add can now do something else, such as add a tune in place of the merge.
            holdMainButton()
            throw CommandError.importTargetsGone(rows: rows)
        } catch CommandError.listNotFound {
            ImportLog.logger.warning("The import failed: the chosen list is gone")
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
