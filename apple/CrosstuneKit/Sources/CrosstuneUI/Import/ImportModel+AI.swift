import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneSync
import Foundation
import os

/// What reads a pasted list that the device likely read badly.
enum TextReader {
    /// The rules of the device, with no question.
    case device
    case askFirst, ai
}

/// How photos and untidy texts are read with AI. Nothing is sent before the person allows that kind,
/// and the stored answer is read again before each send.
extension ImportModel {
    /// The most bytes of a text that the API takes.
    private static let longestText = 50_000
    /// How long a pasted text waits for the number of reads left, which can have to wake the API.
    private static let allowanceWait: Duration = .seconds(5)
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "import")

    /// Asks how many reads are left. Call it when the sheet opens, since it also wakes the API.
    func loadAllowance() async { await reads.load(from: importService()) }

    // MARK: Permission

    /// Stores a yes, and goes on with what the page asked for. `isStrayPress` as in
    /// ``add(isStrayPress:)``.
    func allowAI(isStrayPress: Bool = false) async {
        guard takesMainButtonPress(isStray: isStrayPress), case .permission(let permission) = page,
            let purpose = permissionPurpose, !isReading
        else { return }
        let kind = permission == .photos ? AIReadKind.photos : .text
        let store = store
        let result = await read(for: startReading()) {
            try await Commands(store: store).setAIAllowed(clerkUserID: store.userID, kind: kind, allowed: true)
        }
        switch result {
        case nil: return
        case .failure(let error): report(error)
        case .success:
            analytics.send(.aiReadingAnswered(kind: permission.readingKind, allowed: true))
            switch purpose {
            case .choosePhotos(let picker, let dropped): showPhotos(with: picker, adding: dropped)
            case .readPhotos: readPhotos()
            case .readText(let untidy): readWithAI(untidy)
            }
        }
    }

    /// Goes on without AI. Nothing is sent or stored.
    func declineAI() {
        guard case .permission(let permission) = page, let purpose = permissionPurpose, !isReading, !confirmsDiscard
        else { return }
        analytics.send(.aiReadingAnswered(kind: permission.readingKind, allowed: false))
        switch purpose {
        case .readText(let untidy): Task { await openDeviceReading(of: untidy) }
        case .readPhotos where !photos.tunes.isEmpty: Task { await goOnToPhotoReview() }
        case .choosePhotos where history.previous == .photos: changePage { $0.goBack() }
        case .readPhotos, .choosePhotos: changePage { $0 = ImportPageHistory() }
        }
    }

    /// The dropped photos that wait for the answer about AI.
    var photosBehindQuestion: [ChosenPhoto] {
        if case .choosePhotos(_, let dropped) = permissionPurpose { dropped } else { [] }
    }

    /// Whether the page on show waits for AI to read a text, or for the answer whether it may.
    var isReadingText: Bool {
        if case .readText = permissionPurpose { true } else { awaitedText != nil }
    }

    private func ask(_ permission: ImportPage.Permission, for purpose: AIPermission.Purpose) {
        changePage { $0.open(.permission(permission)) }
        permissionPurpose = purpose
    }

    // MARK: Choosing photos

    /// How many more photos the person can give.
    var roomForPhotos: Int {
        let room = PhotoPages.mostPages - photos.pages.count
        guard reads.limitOnPhotos == nil else { return 0 }
        return max(0, min(room, reads.photosLeft.map { $0 - photosToCount } ?? room))
    }

    /// Whether Premium would let the person read the photos that a limit stops now.
    var canGetMoreReads: Bool { !isOfflineNow() && importService() != nil && reads.limitOnPhotos == .freeLimit }

    /// The photos that will use a read. The ones that are out or were read are not in the reads left.
    var photosToCount: Int { photos.pages.count { $0.isWaiting || $0.hasFailed } }

    /// The free reads that the photos use, never more than there are left.
    var freeReadsToUse: Int { min(photosToCount, reads.freeReadsLeft ?? photosToCount) }

    /// Whether the page of a read shows the photos.
    var showsPhotoReading: Bool { page == .reading && readingKind == .photos }

    /// Opens the page of the photos, after the question about AI unless the person has allowed it.
    /// `asFirstPage` as in ``startOver(at:)``.
    func openPhotos(with picker: PhotoPicker? = nil, adding dropped: [ChosenPhoto] = [], asFirstPage: Bool = false) {
        let page = startReading()
        let store = store
        Task {
            let result = await read(for: page) { await AIPermission.isGiven(for: .photos, in: store) }
            guard let result else { return }
            let isAllowed = (try? result.get()) == true
            // Photos that were read show without a new yes, since nothing more is sent for them. The
            // picker of their page asks.
            let showsPhotos = isAllowed || (dropped.isEmpty && !photos.tunes.isEmpty)
            let allowedPicker = isAllowed ? picker : nil
            if showsPhotos, !asFirstPage, history.next == .photos {
                chooseSource(.photo)
                changePage { $0.goForward() }
                showPicker(allowedPicker)
                return
            }
            replaceImport { model in
                model.chooseSource(.photo)
                if asFirstPage { model.changePage { $0 = ImportPageHistory() } }
                if showsPhotos {
                    model.showPhotos(with: allowedPicker, adding: dropped)
                } else {
                    model.ask(.photos, for: .choosePhotos(picker, dropped: dropped))
                }
            }
        }
    }

    private func showPhotos(with picker: PhotoPicker?, adding dropped: [ChosenPhoto]) {
        changePage { if $0.previous == .photos { $0.goBack() } else { $0.open(.photos) } }
        showPicker(picker)
        addPhotos(dropped)
    }

    private func showPicker(_ picker: PhotoPicker?) {
        guard page == .photos, roomForPhotos > 0 else { return }
        requestedPicker = picker
    }

    /// Shows the camera or the photo library on the page of the photos, while there is room for more.
    /// Asks about AI first when the person has turned it off since.
    func requestPicker(_ picker: PhotoPicker) {
        guard page == .photos, !isReading, !confirmsDiscard, roomForPhotos > 0 else { return }
        let page = startReading()
        let store = store
        Task {
            let result = await read(for: page) { await AIPermission.isGiven(for: .photos, in: store) }
            guard let result else { return }
            guard (try? result.get()) != true else { return showPicker(picker) }
            replaceImport { $0.ask(.photos, for: .choosePhotos(picker, dropped: [])) }
        }
    }

    /// Takes dropped photos: with the others where they show or wait, else on the page of the photos.
    ///
    /// A file is opened as it is taken, so files past the room for photos are left out first.
    func takeDroppedPhotos(_ urls: [URL]) {
        if page == .photos || showsPhotoReading {
            addPhotos(urls.prefix(roomForPhotos).map { .file($0) })
        } else if case .choosePhotos(let picker, let dropped) = permissionPurpose {
            let more = urls.prefix(max(0, roomForPhotos - dropped.count))
            permissionPurpose = .choosePhotos(picker, dropped: dropped + more.map { .file($0) })
        } else if canChoose(.photos) {
            openPhotos(adding: urls.prefix(roomForPhotos).map { .file($0) }, asFirstPage: true)
        } else {
            failure = sourcesNote
        }
    }

    /// Adds photos that the person chose, as many as there is room for. On the page that shows the
    /// read they join it.
    func addPhotos(_ chosen: [ChosenPhoto]) {
        let taken = Array(chosen.prefix(roomForPhotos))
        guard !taken.isEmpty, !isAdding, !isClosed else { return }
        failure = nil
        photos.add(taken) { [weak self] unreadable in
            guard let self, !unreadable.isEmpty, !isClosed else { return }
            failure = ScanCopy.unreadable(unreadable)
            reportReadFailure(.unreadableFile)
        }
        if showsPhotoReading { photos.readWaitingPages(photoRun) }
    }

    // MARK: Reading photos

    /// Reads the photos that have no answer, or opens the review of the ones that were read. A review
    /// of the same photos that the person changed stays, and the photos with no answer show before it.
    func continueFromPhotos() async {
        if !photos.isAllRead, hasEdits, case .photos(photos.pages.map(\.id), _)? = history.nextBasis {
            return showPhotosBeforeReview()
        }
        guard !photos.isAllRead else {
            // The page of the read says which photos have no tunes.
            guard !photos.tunes.isEmpty else { return replaceImport { $0.openReading(of: .photos) } }
            return await goOnToPhotoReview()
        }
        if photos.tunes.isEmpty, connectionNote == nil, reads.canTryPhotos { reads.forgetLastingLimitOnPhotos() }
        // The answer of a photo that is out comes whatever stops the others.
        if !photos.isReading, let stop = stopOnPhotos {
            guard photos.tunes.isEmpty else {
                photos.skipWaitingPages(because: stop)
                return await openPhotoReview()
            }
            // The page shows a limit already.
            if photosNote == nil, let note = sourcesNote {
                failure = note
                if let reason = ImportReadFailure(stop) { reportReadFailure(reason) }
            }
            return
        }
        let (store, hasPagesToSend) = (store, photos.hasPagesToSend)
        let result = await read(for: startReading()) {
            guard hasPagesToSend else { return true }
            return await AIPermission.isGiven(for: .photos, in: store)
        }
        guard let result else { return }
        let isGiven = (try? result.get()) == true
        replaceImport { model in
            if isGiven {
                model.readPhotos()
            } else if model.photos.tunes.isEmpty {
                model.ask(.photos, for: .readPhotos)
            } else {
                // The question comes once the person sends the others.
                model.photos.skipWaitingPages(because: .notAllowed)
                model.openReading(of: .photos)
            }
        }
    }

    /// Why no photo can be sent now, or nil when one can.
    private var stopOnPhotos: PhotoPages.Stop? {
        if isOfflineNow() { return .failure(.offline) }
        if importService() == nil { return .noService }
        let limit = canReadsLeftChange ? reads.lastingLimitOnPhotos : reads.limitOnPhotos
        return limit.map(PhotoPages.Stop.failure)
    }

    /// Whether the number of reads left can still change: a new one is on its way, or a read that is
    /// out can be given back. Such a number stops nothing, and the API refuses what is too many.
    private var canReadsLeftChange: Bool { reads.isLoading || photos.isReading || !textReads.isEmpty }

    /// Shows the photos with no answer before the review that the person changed. The ones that Back
    /// kept from being sent go out now.
    private func showPhotosBeforeReview() {
        openReadingBeforeReview()
        let isInterrupted = photos.stop == nil || photos.stop == .notAllowed
        if photos.isReading || (isInterrupted && photos.pages.contains(where: \.isWaiting)) {
            photos.readWaitingPages(photoRun)
        }
    }

    /// Opens the review of the tunes that were found. The one that Back left stays when it has them all.
    func goOnToPhotoReview() async {
        guard case .photos(_, photos.pagesWithTunes)? = history.nextBasis else { return await openPhotoReview() }
        await goForward(from: .photos(in: photos))
    }

    /// The pages that have no answer, or whose tunes came after the review on show was made.
    var pagesNotInReview: Set<PhotoPage.ID> {
        var reviewed: [PhotoPage.ID] = []
        if case .photos(_, let withTunes)? = history.currentBasis { reviewed = withTunes }
        return Set(photos.pages.filter { !$0.isRead }.map(\.id) + photos.pagesWithTunes).subtracting(reviewed)
    }

    /// Whether the read stopped for a reason that can be over, so the same photos can be sent again.
    var canRetryPhotos: Bool {
        guard showsPhotoReading, !photos.isReading else { return false }
        switch photos.stop {
        case .noService, .failure(.offline): return true
        case .failure: return reads.canTryPhotos
        case .notAllowed, nil: return false
        }
    }

    /// Sends every photo that was not read again.
    func retryPhotos() {
        guard canRetryPhotos else { return }
        reads.forgetLastingLimitOnPhotos()
        photos.read(photoRun)
    }

    /// Sends the photos that no run sends now. Nothing went wrong with them.
    func sendWaitingPhotos() {
        guard showsPhotoReading else { return }
        photos.readWaitingPages(photoRun)
    }

    /// Sends a page that failed once more.
    func retryPage(_ id: PhotoPage.ID) {
        guard showsPhotoReading else { return }
        photos.retry(id, photoRun)
    }

    private func readPhotos() {
        openReading(of: .photos)
        photos.read(photoRun)
    }

    private var photoRun: PhotoPages.Run {
        let (store, page) = (store, pageChanges)
        return PhotoPages.Run(
            service: importService,
            isAllowed: { await AIPermission.isGiven(for: .photos, in: store) },
            readsLeft: canReadsLeftChange ? nil : reads.photosLeft,
            limit: reads.freeReadsLeft == nil ? .monthlyLimit : .freeLimit,
            didFailPage: { [weak self] error in self?.reportReadFailure(ImportReadFailure(error)) },
            didEnd: { [weak self] in
                guard let self else { return }
                // Continue shows now, under a press that was not meant for it.
                holdMainButton()
                if let reason = photos.stop.flatMap(ImportReadFailure.init) { reportReadFailure(reason) }
                Task { await self.photosWereRead(on: page) }
            })
    }

    /// Goes on once no more pages are sent. A page with no tunes, or one that was not read, keeps the
    /// person where it says so. So does a review that the person changed, since going on would ask
    /// about it with no press.
    private func photosWereRead(on page: Int) async {
        if case .failure(let failure) = photos.stop { reads.meet(failure, reading: .photos) }
        reads.startLoad(from: importService())
        await waitForDiscardAnswer()
        // A page that was added can have started a new run.
        guard page == pageChanges, !photos.isReading else { return }
        if photos.stop == .notAllowed {
            ask(.photos, for: .readPhotos)
        } else if !hasEdits, photos.pages.allSatisfy({ $0.tunes?.isEmpty == false }) {
            await goOnToPhotoReview()
        }
    }

    /// Opens the review of the tunes that were found, also when some photos were not read.
    func openPhotoReview() async {
        guard let opening = await readOpening(for: startReading()) else { return }
        replaceImport { model in
            let list = ListRead(tunes: model.photos.tunes, lineCount: 0)
            model.openReview(
                model.makeReview(of: list, by: .ai, opening: opening), from: .photos(in: model.photos))
        }
    }

    /// Why photos that wait were not read, for the page of the read.
    var photoReadingNote: String? {
        switch photos.stop {
        case nil, .notAllowed: nil
        case .noService: ImportCopy.photosAndLinksUnavailable
        case .failure(.offline): ImportCopy.offline
        case .failure(let failure): ImportCopy.limitOnPhotos(failure, allowance: reads.allowance)
        }
    }

    // MARK: Reading a text

    /// Says what reads a list that the device likely read badly. Nil when the person left the page.
    ///
    /// Free reads are few, so each text asks. With Premium the first yes holds.
    /// A text that was sent already needs no question, since nothing more goes out for it.
    func bestReader(of text: String) async -> TextReader? {
        guard textAnswers[text] == nil, textReads[text] == nil else { return .ai }
        guard !isOfflineNow(), let service = importService(), text.utf8.count <= Self.longestText else {
            return .device
        }
        let (reads, store, wait) = (reads, store, Self.allowanceWait)
        let result = await read(for: startReading()) {
            (await reads.allowance(within: wait, from: service), await AIPermission.isGiven(for: .text, in: store))
        }
        guard let result else { return nil }
        guard case .success(let (allowance?, isGiven)) = result, reads.limitOnText == nil else { return .device }
        return allowance.limit == nil && isGiven ? .ai : .askFirst
    }

    func askToRead(_ untidy: AIPermission.UntidyText) { ask(untidy.permission, for: .readText(untidy)) }

    /// Sends the text, and opens the review of what AI found. Without an answer that has tunes, the
    /// review shows what the device found.
    ///
    /// A text that was sent before is not sent again: its answer is used, or waited for.
    func readWithAI(_ untidy: AIPermission.UntidyText) {
        let text = untidy.text
        guard textAnswers[text] == nil else {
            Task { await openReviewWithAnswer(to: untidy) }
            return
        }
        openReading(of: .text)
        awaitedText = text
        if textReads[text] == nil, let service = importService() {
            reads.readDidStart(.text)
            textReads[text] = Task { await sendText(text, with: service) }
        }
        let (page, sent) = (startReading(), textReads[text])
        Task {
            guard await read(for: page, { await sent?.value }) != nil else { return }
            await openReviewWithAnswer(to: untidy)
        }
    }

    /// Opens the review of what AI found in the text, or of what the device found when AI gave no tunes.
    private func openReviewWithAnswer(to untidy: AIPermission.UntidyText) async {
        guard let tunes = textAnswers[untidy.text], !tunes.isEmpty else {
            return await openDeviceReading(of: untidy)
        }
        guard let opening = await readOpening(for: startReading()) else { return }
        open(
            ListRead(tunes: tunes, lineCount: untidy.list.lineCount), by: .ai, opening: opening, from: untidy.basis)
    }

    /// Opens the review of what the device found in a text that AI did not read.
    private func openDeviceReading(of untidy: AIPermission.UntidyText) async {
        guard let opening = await readOpening(for: startReading()) else { return }
        openDeviceReading(of: untidy, opening: opening)
    }

    func openDeviceReading(of untidy: AIPermission.UntidyText, opening: ReviewSession.Opening) {
        guard !untidy.isFile || !untidy.list.tunes.isEmpty else {
            // As for a file that needs no AI, the page of the file says so.
            startOver(at: .file)
            return readFailed(ImportFile.ReadError.noTunes)
        }
        open(untidy.list, by: untidy.list.reader, opening: opening, from: untidy.basis)
    }

    /// Sends one text, and keeps the answer when the read counts.
    private func sendText(_ text: String, with service: any ImportService) async {
        do {
            let tunes = try await service.readText(text) { await self.canSendText(text, with: service) }.tunes
            reads.readDidEnd(.text, isUsed: true)
            guard !Task.isCancelled else { return textReadWasCancelled() }
            textAnswers[text] = tunes
        } catch {
            let failure = error as? ImportFailure
            reads.readDidEnd(.text, isUsed: failure?.usesRead == true)
            guard !Task.isCancelled else { return textReadWasCancelled() }
            if let failure { reads.meet(failure, reading: .text) }
            let kind = error as NSError
            Self.logger.warning("A text could not be read with AI: \(kind.domain, privacy: .public) \(kind.code)")
            if failure?.usesRead == true { textAnswers[text] = [] }
        }
        textReads[text] = nil
        reads.startLoad(from: importService())
    }

    /// Asks how many reads are left, as a cancelled read can be given back. Its place in
    /// ``textReads`` can belong to a newer read of the same text.
    private func textReadWasCancelled() {
        guard !isClosed else { return }
        reads.startLoad(from: importService())
    }

    /// Whether the text can go out now: the page on show waits for it, and the person still allows it.
    private func canSendText(_ text: String, with service: any ImportService) async -> Bool {
        guard await AIPermission.isGiven(for: .text, in: store) else { return false }
        // The account can have changed since this service was asked to read.
        return awaitedText == text && importService() === service
    }

    /// Cancels the reads of texts, and lets their answers go.
    func dropTextReads() {
        for read in textReads.values { read.cancel() }
        textReads = [:]
        textAnswers = [:]
    }
}

extension ImportBasis {
    @MainActor static func photos(in photos: PhotoPages) -> ImportBasis {
        .photos(given: photos.pages.map(\.id), withTunes: photos.pagesWithTunes)
    }
}
