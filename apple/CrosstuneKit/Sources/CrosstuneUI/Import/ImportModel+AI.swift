import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneSync
import Foundation

/// What reads a pasted list that the device likely read badly.
enum TextReader {
    /// The rules of the device, with no question.
    case device(TextNotReadByAI)
    case askFirst, ai
}

/// How photos and untidy texts are read with AI. Nothing is sent before the person allows that kind,
/// and the stored answer is read again before each send.
extension ImportModel {
    /// The most bytes of a text that the API takes.
    private static let longestText = 50_000
    /// How long a pasted text waits for the number of reads left, which can have to wake the API.
    private static let allowanceWait: Duration = .seconds(5)

    /// Asks how many reads are left. Call it when the sheet opens, since it also wakes the API.
    func loadAllowance() async { await reads.load(from: importService()) }

    /// Takes what the plan of the open catalog says about Premium, or nil while that is not known. A new
    /// plan has other limits.
    func planDidChange(isPremium: Bool?) {
        guard let isPremium, isPremium != hasPremium else { return }
        // The sheet asks for the first numbers itself.
        let hasOldNumbers = hasPremium != nil
        hasPremium = isPremium
        canAskOnceMore = isPremium
        if hasOldNumbers { reads.startLoad(from: importService()) }
    }

    /// Asks how many reads are left once more when the API still gives the numbers of the free plan, as
    /// it can learn of Premium after the app. Call it when the person uses the import.
    func askOnceMoreForPremium() {
        guard canAskOnceMore, isPlanNewerThanReads, !reads.isLoading else { return }
        canAskOnceMore = false
        reads.startLoad(from: importService())
    }

    /// Whether the person has Premium and the API gave the numbers of the free plan.
    private var isPlanNewerThanReads: Bool { hasPremium == true && reads.allowance?.limit != nil }

    // MARK: Sending

    /// Whether AI reads something or is about to, so the display stays on. A question about losing the
    /// import can wait for long, and lets the display sleep unless a read is out.
    var isReadingWithAI: Bool {
        let isAboutToSend = photos.isRunning || (page == .reading && readingKind == .text && isReading)
        return !sentReads.isEmpty || (isAboutToSend && !confirmsDiscard)
    }

    /// Returns once no question about losing the import shows and the app is not in the background, and
    /// says whether it had to wait. Nothing goes out before.
    private func waitUntilReadyToSend() async -> Bool {
        let waitedForAnswer = await waitForDiscardAnswer()
        let waitedForReturn = await sentReads.waitForReturn()
        return waitedForAnswer || waitedForReturn
    }

    // MARK: Permission

    /// Stores a yes, and goes on with what the page asked for. `isStrayPress` as in
    /// ``add(isStrayPress:)``.
    func allowAI(isStrayPress: Bool = false) async {
        guard takesMainButtonPress(isStray: isStrayPress), case .permission(let permission) = page,
            let purpose = permissionPurpose, !isReading
        else { return }
        let kind = permission == .photos ? AIReadKind.photos : .text
        let returnCount = sentReads.returnCount
        let page = startReading()
        let yes = AIAnswers.of(store).allow(kind, in: store)
        yesBeingStored = yes
        switch await read(for: page, { try await yes.value }) {
        case nil: return
        case .failure(let error):
            yesBeingStored = nil
            report(error)
        case .success:
            yesBeingStored = nil
            analytics.send(.aiReadingAnswered(kind: permission.readingKind, allowed: true))
            if kind == .photos { declinedPhotos = [] }
            // The app can have been in the background while the yes was stored, or behind the question about
            // losing the import.
            let skipsSync = returnCount == sentReads.returnCount
            switch purpose {
            case .choosePhotos(let picker, let dropped): showPhotos(with: picker, adding: dropped)
            case .readPhotos(let onlyWaiting): readPhotos(onlyWaiting: onlyWaiting, skipsSync: skipsSync)
            case .readText(let untidy):
                declinedTexts.remove(DeclinedTextKey(untidy.text))
                readWithAI(untidy, afterAllow: true, skipsSync: skipsSync)
            }
        }
    }

    /// Whether Not Now takes a press. It also does while a yes is stored, as the later press wins.
    var canDeclineAI: Bool { !isReading || yesBeingStored != nil }

    /// Goes on without AI. Nothing is sent, and a yes that is not used yet is taken back.
    func declineAI() {
        guard case .permission(let permission) = page, let purpose = permissionPurpose, canDeclineAI, !confirmsDiscard
        else { return }
        switch purpose {
        case .readText(let untidy): declinedTexts.insert(DeclinedTextKey(untidy.text))
        case .readPhotos: declinedPhotos.formUnion(photosToSend.map(\.id))
        case .choosePhotos: break
        }
        if let yes = yesBeingStored {
            AIAnswers.of(store).takeBack(yes, in: store)
            // Ends the wait of Allow, so it does not go on.
            stopReading()
        }
        analytics.send(.aiReadingAnswered(kind: permission.readingKind, allowed: false))
        switch purpose {
        // The page stays until its task runs, and must take no other answer meanwhile.
        case .readText(let untidy):
            _ = startReading()
            Task { await openDeviceReading(of: untidy, because: .declined) }
        case .readPhotos where !photos.tunes.isEmpty:
            _ = startReading()
            Task { await goOnToPhotoReview() }
        case .choosePhotos where history.previous == .photos: changePage { $0.goBack() }
        case .readPhotos, .choosePhotos: changePage { $0 = ImportPageHistory() }
        }
    }

    /// The dropped photos that wait for the answer about AI.
    var photosBehindQuestion: [ChosenPhoto] {
        if case .choosePhotos(_, let dropped) = permissionPurpose { dropped.photos } else { [] }
    }

    /// Whether the page on show waits for AI to read a text, or for the answer whether it may.
    var isReadingText: Bool {
        if case .readText = permissionPurpose { true } else { awaitedText != nil }
    }

    /// Whether closing would lose tunes that AI found, or finds now, in a text.
    var hasTextReadToLose: Bool {
        !textReads.isEmpty || textAnswers.values.contains { !$0.isImported && !$0.tunes.isEmpty }
    }

    private func ask(_ permission: ImportPage.Permission, for purpose: AIPermission.Purpose) {
        changePage { $0.open(.permission(permission)) }
        permissionPurpose = purpose
    }

    // MARK: Choosing photos

    /// How many more photos the person can give.
    var roomForPhotos: Int {
        guard reads.limitOnPhotos == nil else { return 0 }
        return max(0, min(roomInImport, roomInReads ?? roomInImport))
    }

    /// How many more photos one import can hold.
    private var roomInImport: Int { PhotoPages.mostPages - photos.pages.count }
    /// How many more photos the reads left can read, or nil when that is not known.
    private var roomInReads: Int? { reads.photosLeft.map { $0 - photosToCount } }

    /// What stops more photos than there is room for. Nil while ``photosNote`` already says why none can
    /// be read.
    var limitOnMorePhotos: PhotosLimit? {
        guard reads.limitOnPhotos == nil else { return nil }
        guard let left = reads.photosLeft, let roomInReads, roomInReads < roomInImport else {
            return .oneImport(PhotoPages.mostPages)
        }
        return reads.freeReadsLeft == nil ? .month(left: left) : .freeReads(left: left)
    }

    /// Whether Premium would let the person read the photos that a limit stops now.
    var canGetMoreReads: Bool { !isOfflineNow() && importService() != nil && reads.limitOnPhotos == .freeLimit }

    /// The photos that will use a read. The ones that are out or were read are not in the reads left.
    var photosToCount: Int { photosToSend.count }
    private var photosToSend: [PhotoPage] { photos.pages.filter { $0.isWaiting || $0.hasFailed } }
    /// Whether a press sends a photo that the person did not want AI to read.
    private var sendsDeclinedPhoto: Bool { photosToSend.contains { declinedPhotos.contains($0.id) } }

    /// The free reads that the photos use, never more than there are left.
    var freeReadsToUse: Int { min(photosToCount, reads.freeReadsLeft ?? photosToCount) }

    /// Whether the page of a read shows the photos.
    var showsPhotoReading: Bool { page == .reading && readingKind == .photos }

    /// Opens the page of the photos, after the question about AI unless the person has allowed it.
    /// `asFirstPage` as in ``startOver(at:)``.
    func openPhotos(
        with picker: PhotoPicker? = nil, adding dropped: AIPermission.DroppedPhotos = .init(),
        asFirstPage: Bool = false
    ) {
        let page = startReading()
        Task {
            guard let isAllowed = await isPhotoReadingAllowed(for: page) else { return }
            // Photos that were read show without a new yes, since nothing more is sent for them. The
            // picker of their page asks.
            let showsPhotos = isAllowed || (dropped.photos.isEmpty && !photos.tunes.isEmpty)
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

    private func showPhotos(with picker: PhotoPicker?, adding dropped: AIPermission.DroppedPhotos) {
        changePage { if $0.previous == .photos { $0.goBack() } else { $0.open(.photos) } }
        showPicker(picker)
        addPhotos(dropped.photos, leftOut: dropped.leftOutCount)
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
        Task {
            guard let isAllowed = await isPhotoReadingAllowed(for: page) else { return }
            guard !isAllowed else { return showPicker(picker) }
            replaceImport { $0.ask(.photos, for: .choosePhotos(picker, dropped: .init())) }
        }
    }

    /// Whether the person allows AI to read photos, or nil once they left the page of this read.
    private func isPhotoReadingAllowed(for page: Int) async -> Bool? {
        let store = store
        let result = await read(for: page) { await AIPermission.isGiven(for: .photos, in: store) }
        return result.map { (try? $0.get()) == true }
    }

    /// Takes dropped photos: with the others where they show or wait, else on the page of the photos.
    ///
    /// A file is opened as it is taken, so files past the room for photos are left out first.
    func takeDroppedPhotos(_ items: [DroppedItem]) {
        let taken = items.prefix(max(0, roomForPhotos - photosBehindQuestion.count))
        let leftOutCount = items.count - taken.count
        if page == .photos || showsPhotoReading {
            addPhotos(taken.map { $0.photo() }, leftOut: leftOutCount)
        } else if case .choosePhotos(let picker, var dropped) = permissionPurpose {
            dropped.photos += taken.map { $0.photo() }
            dropped.leftOutCount += leftOutCount
            permissionPurpose = .choosePhotos(picker, dropped: dropped)
        } else if canChoose(.photos) {
            openPhotos(adding: .init(photos: taken.map { $0.photo() }, leftOutCount: leftOutCount), asFirstPage: true)
        } else {
            failure = sourcesNote
            return reportReadFailure(reasonAICannotBeReached(limit: reads.limitOnPhotos) ?? .other, of: .photo)
        }
        // None of them had room.
        if let limit = reads.limitOnPhotos { reportReadFailure(ImportReadFailure(limit), of: .photo) }
    }

    /// Why nothing can be sent to AI now, or nil when it can.
    private func reasonAICannotBeReached(limit: ImportFailure?) -> ImportReadFailure? {
        if isOfflineNow() { return .offline }
        return importService() == nil ? .other : limit.map { ImportReadFailure($0) }
    }

    /// Adds photos that the person chose, as many as there is room for, and says why when some are left
    /// out. On the page that shows the read they join it. `leftOutCount` says how many more they chose.
    func addPhotos(_ chosen: [ChosenPhoto], leftOut leftOutCount: Int = 0) {
        let taken = Array(chosen.prefix(roomForPhotos))
        let isAnyLeftOut = leftOutCount > 0 || taken.count < chosen.count
        let note = isAnyLeftOut ? noteOnPhotosLeftOut(added: taken.count) : nil
        guard !taken.isEmpty || note != nil, !isAdding, !isClosed else { return }
        failure = note
        guard !taken.isEmpty else { return }
        photos.add(taken) { [weak self] unreadable in
            guard let self, !unreadable.isEmpty, !isClosed else { return }
            // Both can be true of the same photos, and this one often comes at once.
            let stillShown = failure == note ? note : nil
            failure = [ScanCopy.unreadable(unreadable), stillShown].compactMap(\.self).joined(separator: " ")
            // Not once the person left the photos, whose source is then not the chosen one.
            if page == .photos || showsPhotoReading { reportReadFailure(.unreadableFile) }
        }
        if showsPhotoReading {
            photos.readWaitingPages(
                photos.isRunning ? photoRun(checkedBy: answerCheck(for: .photos)) : newPhotoRun())
        }
    }

    /// Why some photos were left out, or nil when the page says it already. The page of a read does not
    /// show ``photosNote``, only what stopped that read.
    private func noteOnPhotosLeftOut(added: Int) -> String? {
        if let limitOnMorePhotos { return ImportCopy.photosLeftOut(added: added, limit: limitOnMorePhotos) }
        return showsPhotoReading && photoReadingNote == nil ? photosNote : nil
    }

    /// Lets a photo go before AI reads it. The others are numbered again, also in the review that Back
    /// left. Gives false when it stays, or is gone already.
    @discardableResult
    func removePhoto(_ id: PhotoPage.ID) -> Bool {
        guard page == .photos, !isReading, !confirmsDiscard, let number = photos.remove(id) else { return false }
        failure = nil
        review?.photoWasRemoved(number: number)
        // With no photo left to try, nothing else could show that such a limit is over.
        if !photos.hasPagesToSend { reads.forgetLastingLimitOnPhotos() }
        return true
    }

    // MARK: Reading photos

    /// Reads the photos that have no answer, or opens the review of the ones that were read. A review
    /// of the same photos that the person changed stays, and the photos with no answer show before it.
    func continueFromPhotos() async {
        if !photos.isAllRead, hasEdits, case .photos(let given, _)? = history.nextBasis,
            photos.pages.allSatisfy({ given.contains($0.id) })
        {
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
                if let reason = ImportReadFailure(stop) { reportPhotoFailure(reason) }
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
        let isGiven = (try? result.get()) == true && !sendsDeclinedPhoto
        replaceImport { model in
            if isGiven {
                model.readPhotos()
            } else if model.photos.tunes.isEmpty {
                model.ask(.photos, for: .readPhotos(onlyWaiting: false))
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
        showReading(of: .photos) { $0.openBeforeNext(.reading) }
        let isInterrupted = photos.stop == nil || photos.stop == .notAllowed
        if photos.isReading || (isInterrupted && photos.pages.contains(where: \.isWaiting)) {
            photos.readWaitingPages(newPhotoRun())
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
        photos.read(newPhotoRun())
    }

    /// Sends the photos that no run sends now. Nothing went wrong with them.
    func sendWaitingPhotos() {
        guard showsPhotoReading else { return }
        photos.readWaitingPages(newPhotoRun())
    }

    /// Sends a page that failed once more.
    func retryPage(_ id: PhotoPage.ID) {
        guard showsPhotoReading else { return }
        photos.retry(id, newPhotoRun())
    }

    /// Opens the page of the read, and sends the photos with no answer. `onlyWaiting` leaves out the ones
    /// that failed, as the API can have counted those reads. `skipsSync` says that the press is itself
    /// the newest answer, so no sync comes before the first photo.
    private func readPhotos(onlyWaiting: Bool = false, skipsSync: Bool = false) {
        openReading(of: .photos)
        let run = newPhotoRun(skipsSync: skipsSync)
        if onlyWaiting { photos.readWaitingPages(run) } else { photos.read(run) }
    }

    /// The check of one press that can send photos or texts by the stored answer. `skipsSync` says that the
    /// press is itself the newest answer.
    private func answerCheck(for kind: AIReadKind, skipsSync: Bool = false) -> AnswerCheck {
        AnswerCheck(
            kind, in: store, sync: syncAnswers, skipsSync: skipsSync,
            isDeclined: kind == .photos && sendsDeclinedPhoto, sleep: sleep)
    }

    /// A run that the person started, whose failures are reported again.
    private func newPhotoRun(skipsSync: Bool = false) -> PhotoPages.Run {
        reportedPhotoFailures = []
        return photoRun(checkedBy: answerCheck(for: .photos, skipsSync: skipsSync))
    }

    private func reportPhotoFailure(_ reason: ImportReadFailure) {
        guard reportedPhotoFailures.insert(reason).inserted else { return }
        reportReadFailure(reason)
    }

    private func photoRun(checkedBy check: AnswerCheck) -> PhotoPages.Run {
        let page = pageChanges
        return PhotoPages.Run(
            service: importService,
            check: check,
            // An import that is gone has nothing to send, which the run says itself.
            waitUntilReady: { [weak self] in await self?.waitUntilReadyToSend() ?? false },
            readsLeft: canReadsLeftChange ? nil : reads.photosLeft,
            limit: reads.freeReadsLeft == nil ? .monthlyLimit : .freeLimit,
            didFailPage: { [weak self] error in
                guard let self else { return }
                reportPhotoFailure(readFailure(error))
            },
            didEnd: { [weak self] in
                guard let self else { return }
                // Continue shows now, under a press that was not meant for it.
                holdMainButton()
                if let reason = photos.stop.flatMap(ImportReadFailure.init) { reportPhotoFailure(reason) }
                Task { await self.photosWereRead(on: page) }
            })
    }

    /// Goes on once no more pages are sent. A page with no tunes, or one that was not read, keeps the
    /// person where it says so. So does a review that the person changed, since going on would ask
    /// about it with no press. The question about AI never takes the place of tunes that just came.
    private func photosWereRead(on page: Int) async {
        if case .failure(let failure) = photos.stop { reads.meet(failure, reading: .photos) }
        reads.startLoad(from: importService())
        await waitForDiscardAnswer()
        // A page that was added can have started a new run.
        guard page == pageChanges, !photos.isReading else { return }
        if photos.stop == .notAllowed {
            if !photos.hasReadInLastRun { ask(.photos, for: .readPhotos(onlyWaiting: true)) }
        } else if !hasEdits, photos.pages.allSatisfy({ $0.tunes?.isEmpty == false }) {
            await goOnToPhotoReview()
        }
    }

    /// Opens the review of the tunes that were found, also when some photos were not read.
    func openPhotoReview() async {
        guard let opening = await readOpening(for: startReading()) else { return }
        replaceImport { model in
            model.open(
                ListRead(tunes: model.photos.tunes, lineCount: 0), by: .ai, opening: opening,
                from: .photos(in: model.photos))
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

    /// Waits for the number of reads left when `text` could be sent, and gives whether the person has
    /// allowed AI to read texts, on any device. Nil when the person left the page. Without `checksAnswer`
    /// it only waits, and ``checkToRead(_:)`` gives the answer later.
    func prepareToRead(_ text: String, checksAnswer: Bool) async -> Bool? {
        let key = TextKey(text)
        let wasSent = isSent(key)
        let askedService = wasSent ? nil : serviceToRead(text)
        let (reads, wait, isOutdated) = (reads, Self.allowanceWait, isPlanNewerThanReads)
        let check = checksAnswer ? checkToRead(text) : nil
        let result = await read(for: startReading()) {
            // Both at once, so the person waits for the longer one only.
            async let isAllowed = check?.isAllowed() ?? false
            if let askedService {
                _ = await reads.allowance(within: wait, from: askedService, isOutdated: isOutdated)
            }
            return await isAllowed
        }
        // The read that this text would have joined ended meanwhile, so the press needs its own answer.
        if result != nil, wasSent, !isSent(key) { return await prepareToRead(text, checksAnswer: checksAnswer) }
        return result.map { (try? $0.get()) == true }
    }

    /// Starts the check of a press that can send this text. Nil when the person is asked anyway, and for a
    /// text that was sent, whose read ``readWithAI(_:afterAllow:skipsSync:)`` joins.
    func checkToRead(_ text: String) -> AnswerCheck? {
        let key = TextKey(text)
        // Without an account the answer is always here at once.
        if syncAnswers != nil {
            let isFreePlan = hasPremium == false || (reads.allowance?.limit != nil && !isPlanNewerThanReads)
            let isDeclined = declinedTexts.contains(DeclinedTextKey(text))
            guard !isSent(key), serviceToRead(text) != nil, !isFreePlan, !isDeclined else { return nil }
        }
        let check = answerCheck(for: .text)
        useCheck(check, for: key)
        return check
    }

    /// Makes `check` the one that decides whether the text goes out.
    private func useCheck(_ check: AnswerCheck, for key: TextKey) {
        textChecks[key]?.cancel()
        textChecks[key] = check
    }

    /// What can read this text now, or nil when nothing can.
    private func serviceToRead(_ text: String) -> (any ImportService)? {
        text.utf8.count <= Self.longestText && !isOfflineNow() ? importService() : nil
    }

    /// Says what reads a list that the device likely read badly. Call it right before the list is read,
    /// and never keep the result: a read that is out can fail while a question shows.
    ///
    /// Free reads are few, so each send asks. With Premium the first yes holds, which `isAllowed` says,
    /// but not for a text that the person declined. A text that was sent already needs no question, since
    /// nothing more goes out for it. One that is on its way can still wait to be sent, so a declined one
    /// asks.
    func reader(of text: String, isAllowed: Bool) -> TextReader {
        let key = TextKey(text)
        let isDeclined = declinedTexts.contains(DeclinedTextKey(text))
        guard textAnswers[key] == nil, textReads[key] == nil || isDeclined else { return .ai }
        guard text.utf8.count <= Self.longestText else { return .device(.tooLong) }
        if let reason = reasonAICannotBeReached(limit: reads.limitOnText) { return .device(.noAnswer(reason)) }
        guard let allowance = reads.allowance else { return .device(.noAnswer(.other)) }
        let isYesHeld = allowance.limit == nil && hasPremium != false && !isDeclined
        return isAllowed && isYesHeld ? .ai : .askFirst
    }

    /// Whether AI has read this text, or reads it now.
    private func isSent(_ key: TextKey) -> Bool { textAnswers[key] != nil || textReads[key] != nil }

    func askToRead(_ untidy: AIPermission.UntidyText) { ask(untidy.permission, for: .readText(untidy)) }

    /// Sends the text, and opens the review of what AI found. Without an answer that has tunes, the
    /// review shows what the device found.
    ///
    /// A text that was sent before is not sent again: its answer is used, or waited for. It can still wait
    /// for its next try, which then goes by the answer of this press. `afterAllow` says that the press is
    /// itself an answer, and `skipsSync` that it is still the newest one.
    func readWithAI(_ untidy: AIPermission.UntidyText, afterAllow: Bool = false, skipsSync: Bool = false) {
        let key = untidy.key
        guard textAnswers[key] == nil else {
            Task { await openReviewWithAnswer(to: untidy) }
            return
        }
        openReading(of: .text)
        awaitedText = key
        if afterAllow || textReads[key] != nil {
            useCheck(answerCheck(for: .text, skipsSync: skipsSync), for: key)
        }
        if textReads[key] == nil, let service = importService() {
            reads.readDidStart(.text)
            textReads[key] = Task { await sendText(untidy.text, key, with: service) }
        }
        let (page, sent) = (startReading(), textReads[key])
        Task {
            guard case .success(let failure)? = await read(for: page, { await sent?.value }) else { return }
            if textAnswers[key] == nil, textChecks[key]?.needsQuestion == true { return askToRead(untidy) }
            await openReviewWithAnswer(
                to: untidy, orBecause: failure ?? reasonAICannotBeReached(limit: nil) ?? .other)
        }
    }

    /// Opens the review of what AI found in the text, or of what the device found when AI gave no tunes.
    /// `failure` says why there is no answer.
    private func openReviewWithAnswer(
        to untidy: AIPermission.UntidyText, orBecause failure: ImportReadFailure = .other
    ) async {
        guard let answer = textAnswers[untidy.key] else {
            return await openDeviceReading(of: untidy, because: .noAnswer(failure))
        }
        let tunes = answer.tunes
        guard !tunes.isEmpty else {
            return await openDeviceReading(of: untidy, because: .foundNoTunes(answer.failure))
        }
        guard let opening = await readOpening(for: startReading()) else { return }
        open(
            ListRead(tunes: tunes, lineCount: untidy.list.lineCount), by: .ai,
            untidyText: UntidyTextResult(key: untidy.key, notReadByAI: nil), opening: opening, from: untidy.basis)
    }

    /// Opens the review of what the device found in a text that AI did not read.
    private func openDeviceReading(of untidy: AIPermission.UntidyText, because reason: TextNotReadByAI) async {
        guard let opening = await readOpening(for: startReading()) else { return }
        openDeviceReading(of: untidy, because: reason, opening: opening)
    }

    /// The person's own choice about the text comes before any other `reason`.
    func openDeviceReading(
        of untidy: AIPermission.UntidyText, because reason: TextNotReadByAI, opening: ReviewSession.Opening
    ) {
        guard !untidy.isFile || !untidy.list.tunes.isEmpty else {
            // As for a file that needs no AI, the page of the file says so.
            startOver(at: .file)
            return readFailed(ImportFile.ReadError.noTunes)
        }
        let isDeclined = declinedTexts.contains(DeclinedTextKey(untidy.text))
        let result = UntidyTextResult(key: untidy.key, notReadByAI: isDeclined ? .declined : reason)
        if let failure = result.notReadByAI?.failure, !opening.isAIReadingTurnedOff,
            textAnswers[untidy.key]?.isFailureReported != true
        {
            reportReadFailure(failure)
            textAnswers[untidy.key]?.isFailureReported = true
        }
        open(untidy.list, by: untidy.list.reader, untidyText: result, opening: opening, from: untidy.basis)
    }

    /// Sends one text, and keeps the answer when the read counts. Gives why no answer came, or nil when
    /// one did.
    private func sendText(
        _ text: String, _ key: TextKey, with service: any ImportService
    ) async -> ImportReadFailure? {
        var reason: ImportReadFailure?
        let readID = UUID()
        defer { sentReads.didEnd(readID) }
        do {
            let tunes = try await service.readText(text) {
                await self.sentReads.send(readID) { await self.canSendText(text, key, with: service) }
            }.tunes
            reads.readDidEnd(.text, isUsed: true)
            guard !Task.isCancelled else { return textReadWasCancelled() }
            textAnswers[key] = TextAnswer(tunes: tunes)
        } catch {
            let failure = error as? ImportFailure
            reads.readDidEnd(.text, isUsed: failure?.usesRead == true)
            guard !Task.isCancelled else { return textReadWasCancelled() }
            if let failure { reads.meet(failure, reading: .text) }
            ImportLog.failure("A text could not be read with AI", error)
            if failure?.usesRead == true {
                textAnswers[key] = TextAnswer(tunes: [], failure: readFailure(error))
            } else {
                reason = readFailure(error)
            }
        }
        textReads[key] = nil
        reads.startLoad(from: importService())
        return reason
    }

    /// Asks how many reads are left, as a cancelled read can be given back. Its place in
    /// ``textReads`` can belong to a newer read of the same text. Gives no reason, as no page waits for
    /// one.
    private func textReadWasCancelled() -> ImportReadFailure? {
        if !isClosed { reads.startLoad(from: importService()) }
        return nil
    }

    /// Whether the text can go out now: the page on show waits for it, and the person still allows it.
    private func canSendText(_ text: String, _ key: TextKey, with service: any ImportService) async -> Bool {
        let isAllowed = await AnswerCheck.isAllowed(
            byNewest: { textChecks[key] }, waitUntilReady: { await waitUntilReadyToSend() })
        guard isAllowed else {
            // The person turned AI off after the press, so they are not asked about this text again.
            if textChecks[key]?.needsQuestion == false, await !AIPermission.isGiven(for: .text, in: store) {
                declinedTexts.insert(DeclinedTextKey(text))
            }
            return false
        }
        // The account can have changed since this service was asked to read.
        return awaitedText == key && importService() === service
    }

    /// Cancels the reads of texts, and lets their answers and every Not Now go.
    func dropTextReads() {
        for read in textReads.values { read.cancel() }
        textReads = [:]
        textAnswers = [:]
        for check in textChecks.values { check.cancel() }
        textChecks = [:]
        declinedTexts = []
        declinedPhotos = []
    }
}

extension ImportBasis {
    @MainActor static func photos(in photos: PhotoPages) -> ImportBasis {
        .photos(given: photos.pages.map(\.id), withTunes: photos.pagesWithTunes)
    }
}
