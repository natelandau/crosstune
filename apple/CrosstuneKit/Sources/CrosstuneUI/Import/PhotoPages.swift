import CrosstuneCommands
import CrosstuneSync
import Foundation
import Observation

/// The photos of one import, in the order that the person gave them, and the run that reads them
/// with AI.
///
/// Each read costs the person one of a few, so a page that was read is never sent again.
@MainActor
@Observable
final class PhotoPages {
    /// Why a run ended with pages that were not sent.
    enum Stop: Equatable {
        /// The person has not allowed photos to be sent, or no longer does.
        case notAllowed
        /// The account that reads photos is gone.
        case noService
        /// A limit, or a reason that holds for every page.
        case failure(ImportFailure)
    }

    /// What a run needs from the import.
    struct Run {
        let service: @MainActor () -> (any ImportService)?
        /// The answer about AI for the last press that sends pages of this run.
        fileprivate(set) var check: AnswerCheck
        /// Returns once a page may go out, as ``AnswerCheck/isAllowed(byNewest:waitUntilReady:)`` asks.
        let waitUntilReady: @MainActor () async -> Bool
        /// How many pages can still be read, or nil when that is not known.
        let readsLeft: Int?
        /// The limit that the pages after ``readsLeft`` meet.
        let limit: ImportFailure
        /// Called for each page that could not be read or has no tunes, while the run goes on.
        let didFailPage: @MainActor (any Error) -> Void
        let didEnd: @MainActor () -> Void
    }

    /// The most photos that one import holds.
    static let mostPages = 20
    private static let mostSending = 2

    /// Decodes the pages for the review. It lets the last page go with the pages.
    @ObservationIgnored private(set) var decoder = PhotoDecoder()
    /// Counts the pages that are out, with the texts of the import.
    private let sentReads: SentReads
    private(set) var pages: [PhotoPage] = []
    /// Why the last run did not send every page.
    private(set) var stop: Stop?
    private var run: Run?
    /// Whether an answer came for a page since the last run started.
    private(set) var hasReadInLastRun = false
    /// The reads left for the pages that the run has not sent.
    private var readsLeft: Int?
    private var sends: [Int: Task<Void, Never>] = [:]
    private var sendCount = 0
    /// Called when the last page that was out has its answer, after its run was stopped.
    @ObservationIgnored var didFinishWithoutRun: (() -> Void)?
    /// Called for each page that goes out.
    @ObservationIgnored var didStartRead: (() -> Void)?
    /// Called for each page that is no longer out, before anything else learns of it. Says whether it
    /// used one of the person's reads.
    @ObservationIgnored var didEndRead: ((_ isUsed: Bool) -> Void)?
    /// Ends once the last send has asked for the stored answer, or is over.
    private var lastTurn: AsyncStream<Void>?
    private var pageCount = 0
    /// The photos that have no page image yet.
    @ObservationIgnored private var originals: [PhotoPage.ID: ChosenPhoto] = [:]
    private(set) var preparing: Task<Void, Never>?

    init(sentReads: SentReads) { self.sentReads = sentReads }

    /// The answer about AI that the pages still to send go by.
    var answerCheck: AnswerCheck? { run?.check }
    /// Whether a run sends pages.
    var isRunning: Bool { run != nil }
    /// Whether an answer can still come, also for a page of a run that was stopped.
    var isReading: Bool { isRunning || pages.contains(where: \.isSending) }
    /// Whether a page has no answer, and none can come before it is sent.
    var hasPagesToSend: Bool { pages.contains { $0.isWaiting || $0.hasFailed } }
    var isPreparing: Bool { pages.contains { $0.image == nil } }
    var isAllRead: Bool { pages.allSatisfy(\.isRead) }

    /// The tunes of the pages that were read, each with the number of its page.
    var tunes: [FoundTune] {
        pages.enumerated().flatMap { index, page in
            (page.tunes ?? []).map { tune in
                var tune = tune
                tune.page = index + 1
                return tune
            }
        }
    }

    var pagesWithTunes: [PhotoPage.ID] { pages.filter { $0.tunes?.isEmpty == false }.map(\.id) }

    // MARK: Choosing

    /// Adds photos after the ones there are, and prepares them one at a time, as each can be large. An
    /// original is let go once its page is ready. `didPrepare` gets the names of the ones that could
    /// not be opened, which are left out.
    func add(_ photos: [ChosenPhoto], didPrepare: @escaping @MainActor ([String]) -> Void) {
        let added = photos.map { photo in
            pageCount += 1
            originals[pageCount] = photo
            return pageCount
        }
        pages += added.map { PhotoPage(id: $0) }
        let earlier = preparing
        preparing = Task { [weak self] in
            await earlier?.value
            var unreadable: [String] = []
            for id in added {
                guard let self else { return }
                // The person let it go before its turn.
                guard let photo = originals.removeValue(forKey: id) else { continue }
                let result = await Task.detached(priority: .userInitiated, operation: photo.load).result
                if !show(result, on: id) { unreadable.append(photo.name) }
                sendWaitingPages()
            }
            didPrepare(unreadable)
        }
    }

    /// Gives a page its image, or takes the page away when there is none.
    private func show(_ result: Result<PageImage, any Error>, on id: PhotoPage.ID) -> Bool {
        guard let index = pages.firstIndex(where: { $0.id == id }) else { return true }
        switch result {
        case .success(let image):
            pages[index].image = image
            return true
        case .failure(let error):
            pages.remove(at: index)
            ImportLog.failure("A photo could not be opened", error)
            return false
        }
    }

    /// The photo whose button takes the place of the one of `id` once that photo is let go. Nil when there
    /// is none, and when `id` is gone already.
    func removablePage(nextTo id: PhotoPage.ID) -> PhotoPage.ID? {
        guard let index = pages.firstIndex(where: { $0.id == id }) else { return nil }
        let next = pages[(index + 1)...].first(where: \.canBeRemoved) ?? pages[..<index].last(where: \.canBeRemoved)
        return next?.id
    }

    /// Lets one photo go, unless ``PhotoPage/canBeRemoved`` says no. Gives the number that the page had,
    /// since the pages after it get other ones.
    func remove(_ id: PhotoPage.ID) -> Int? {
        guard let index = pages.firstIndex(where: { $0.id == id }), pages[index].canBeRemoved else { return nil }
        originals[id] = nil
        pages.remove(at: index)
        // Nothing is left that it stopped.
        if !hasPagesToSend { stop = nil }
        return index + 1
    }

    /// Lets every photo go, with what was read from it.
    func clear() {
        for send in sends.values { send.cancel() }
        keepOnly([])
    }

    /// Lets the other photos go. A page to keep can still be out, and then gets its answer.
    func keepOnly(_ kept: Set<PhotoPage.ID>) {
        stopReading()
        if kept.isEmpty { preparing?.cancel() }
        originals = originals.filter { kept.contains($0.key) }
        decoder = PhotoDecoder()
        pages.removeAll { !kept.contains($0.id) }
        stop = nil
    }

    // MARK: Reading

    /// Sends the pages that were not read, in order and two at a time. A page added meanwhile joins
    /// them.
    func read(_ run: Run) {
        for index in pages.indices where pages[index].hasFailed { pages[index].reading = .waiting }
        start(run)
    }

    /// Sends the pages that wait, and not the ones that failed. A run that sends pages takes them
    /// itself, and every page that it sends from now on is checked for this press.
    func readWaitingPages(_ run: Run) {
        guard let current = self.run else { return start(run) }
        current.check.cancel()
        self.run?.check = run.check
        sendWaitingPages()
    }

    /// Sends one page that failed once more, with the pages that wait.
    func retry(_ id: PhotoPage.ID, _ run: Run) {
        guard let index = pages.firstIndex(where: { $0.id == id }), pages[index].hasFailed else { return }
        pages[index].reading = .waiting
        readWaitingPages(run)
    }

    /// Starts a run. The pages that an earlier run sent take part in it.
    private func start(_ run: Run) {
        stop = nil
        hasReadInLastRun = false
        self.run = run
        readsLeft = run.readsLeft
        sendWaitingPages()
    }

    /// Stops the run, and does not say that it ended. No page goes out from now on. The ones that are
    /// out are paid for, so they finish and keep their answer.
    func stopReading() {
        run?.check.cancel()
        run = nil
    }

    /// Says why the pages that wait are not sent, when no run tries to.
    func skipWaitingPages(because stop: Stop) { self.stop = stop }

    private func sendWaitingPages() {
        guard let run else { return }
        while stop == nil, readsLeft != 0, pages.count(where: \.isSending) < Self.mostSending,
            let index = pages.firstIndex(where: \.isWaiting), let image = pages[index].image
        {
            pages[index].reading = .sending
            didStartRead?()
            readsLeft = readsLeft.map { $0 - 1 }
            sendCount += 1
            let (send, id, earlierTurn) = (sendCount, pages[index].id, lastTurn)
            let (turn, endTurn) = AsyncStream.makeStream(of: Void.self)
            lastTurn = turn
            sends[send] = Task {
                // One after the other, so the pages are sent in order.
                if let earlierTurn { for await _ in earlierTurn {} }
                await self.send(image, of: id, number: index + 1) { endTurn.finish() }
                endTurn.finish()
                sends[send] = nil
            }
        }
        // A page that is sent now can give its read back.
        if stop == nil, readsLeft == 0, pages.contains(where: \.isWaiting), !pages.contains(where: \.isSending) {
            stop = .failure(run.limit)
        }
        let isDone = stop != nil || !pages.contains(where: \.isWaiting)
        guard isDone, !pages.contains(where: \.isSending) else { return }
        self.run = nil
        run.didEnd()
    }

    /// Whether a page can go out now: a run wants it, nothing has stopped that run, and the person
    /// still allows it.
    private func canSend(with service: any ImportService) async -> Bool {
        guard let waitUntilReady = run?.waitUntilReady else { return false }
        let isAllowed = await AnswerCheck.isAllowed(
            byNewest: { self.stop == nil ? self.run?.check : nil }, waitUntilReady: waitUntilReady)
        guard let run, stop == nil else { return false }
        // The account can have changed since this service was asked to read.
        let current = run.service()
        if current == nil { stop = .noService } else if !isAllowed { stop = .notAllowed }
        return isAllowed && current === service
    }

    private func send(
        _ image: PageImage, of id: PhotoPage.ID, number: Int, didAsk: @escaping @Sendable () -> Void
    ) async {
        guard let run, stop == nil else { return finish(id, .waiting) }
        guard let service = run.service() else {
            stop = .noService
            return finish(id, .waiting)
        }
        let readID = UUID()
        defer { sentReads.didEnd(readID) }
        do {
            let result = try await service.readPhoto(image.jpeg, page: number) {
                defer { didAsk() }
                return await self.sentReads.send(readID) { await self.canSend(with: service) }
            }
            if result.tunes.isEmpty { self.run?.didFailPage(ImportFile.ReadError.noTunes) }
            finish(id, .read(result.tunes), isUsed: true)
        } catch {
            let failure = error as? ImportFailure
            // The person let the photos go, which cancels their sends.
            guard pages.contains(where: { $0.id == id }) else {
                didEndRead?(false)
                return
            }
            // The API may have counted it, and then refuses the page after the last read itself.
            readsLeft = readsLeft.map { $0 + 1 }
            switch failure {
            // Either the stop says why, or the run was stopped. The next run sends the page.
            case .notAllowed: finish(id, .waiting)
            case .freeLimit, .dailyLimit, .monthlyLimit, .notConfigured, .offline:
                if stop == nil { stop = failure.map(Stop.failure) }
                finish(id, .waiting)
            default:
                ImportLog.failure("A photo could not be read", error)
                // Nil once the person left the page that shows the read.
                self.run?.didFailPage(error)
                let hasNoResponse = if case .noResponse = failure { true } else { false }
                finish(id, .failed(hasNoResponse: hasNoResponse), isUsed: failure?.usesRead == true)
            }
        }
    }

    private func finish(_ id: PhotoPage.ID, _ reading: PhotoPage.Reading, isUsed: Bool = false) {
        didEndRead?(isUsed)
        if let index = pages.firstIndex(where: { $0.id == id }), !pages[index].isRead {
            pages[index].reading = reading
            if pages[index].isRead { hasReadInLastRun = true }
        }
        guard !isRunning else { return sendWaitingPages() }
        if !isReading { didFinishWithoutRun?() }
    }
}
