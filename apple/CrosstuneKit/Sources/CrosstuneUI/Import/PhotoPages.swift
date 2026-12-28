import CrosstuneCommands
import CrosstuneSync
import Foundation
import Observation
import os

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
        /// Asked right before every send.
        let isAllowed: @Sendable () async -> Bool
        /// How many pages can still be read, or nil when that is not known.
        let readsLeft: Int?
        /// The limit that the pages after ``readsLeft`` meet.
        let limit: ImportFailure
        let didEnd: @MainActor () -> Void
    }

    /// The most photos that one import holds.
    static let mostPages = 20
    private static let mostSending = 2

    /// Decodes the pages for the review. It lets the last page go with the pages.
    @ObservationIgnored private(set) var decoder = PhotoDecoder()
    private(set) var pages: [PhotoPage] = []
    /// Why the last run did not send every page.
    private(set) var stop: Stop?
    private var run: Run?
    /// The reads left for the pages that the run has not sent.
    private var readsLeft: Int?
    /// Tells a send of a run that was stopped from the ones of the run after it.
    private var runCount = 0
    private var sends: [Int: Task<Void, Never>] = [:]
    private var sendCount = 0
    /// Whether the run waits for the sends of the one before it, whose answers can still come.
    private var waitsForEarlierSends = false
    /// Ends once the last send has asked for the stored answer, or is over.
    private var lastTurn: AsyncStream<Void>?
    private var pageCount = 0
    /// The photos that have no page image yet.
    @ObservationIgnored private var originals: [PhotoPage.ID: ChosenPhoto] = [:]
    private(set) var preparing: Task<Void, Never>?
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "import")

    var isReading: Bool { run != nil }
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
                guard let self, let photo = originals.removeValue(forKey: id) else { return }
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
            log(error, "A photo could not be opened")
            return false
        }
    }

    /// Lets every photo go, with what was read from it.
    func clear() {
        stopReading()
        preparing?.cancel()
        originals = [:]
        decoder = PhotoDecoder()
        pages = []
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
    /// itself.
    func readWaitingPages(_ run: Run) {
        if self.run == nil { start(run) } else { sendWaitingPages() }
    }

    /// Sends one page that failed once more, with the pages that wait.
    func retry(_ id: PhotoPage.ID, _ run: Run) {
        guard let index = pages.firstIndex(where: { $0.id == id }), pages[index].hasFailed else { return }
        pages[index].reading = .waiting
        readWaitingPages(run)
    }

    /// Starts a run once no send of an earlier one is left, since a page can still get its answer from
    /// that one.
    private func start(_ run: Run) {
        stopReading()
        stop = nil
        self.run = run
        readsLeft = run.readsLeft
        guard !sends.isEmpty else { return sendWaitingPages() }
        waitsForEarlierSends = true
        let runCount = runCount
        Task {
            await finishSends()
            guard runCount == self.runCount else { return }
            waitsForEarlierSends = false
            sendWaitingPages()
        }
    }

    /// Stops the run, and does not say that it ended. A page whose answer still comes keeps it.
    func stopReading() {
        runCount += 1
        run = nil
        waitsForEarlierSends = false
        for send in sends.values { send.cancel() }
        for index in pages.indices where pages[index].isSending { pages[index].reading = .waiting }
    }

    /// Waits until no send runs, also of a run that was stopped.
    func finishSends() async {
        for send in sends.values { await send.value }
    }

    private func sendWaitingPages() {
        guard let run, !waitsForEarlierSends else { return }
        while stop == nil, readsLeft != 0, pages.count(where: \.isSending) < Self.mostSending,
            let index = pages.firstIndex(where: \.isWaiting), let image = pages[index].image
        {
            pages[index].reading = .sending
            readsLeft = readsLeft.map { $0 - 1 }
            sendCount += 1
            let (send, id, runCount, earlierTurn) = (sendCount, pages[index].id, runCount, lastTurn)
            let (turn, endTurn) = AsyncStream.makeStream(of: Void.self)
            lastTurn = turn
            sends[send] = Task {
                // One after the other, so the pages are sent in order.
                if let earlierTurn { for await _ in earlierTurn {} }
                await self.send(image, of: id, number: index + 1, in: run, runCount) {
                    defer { endTurn.finish() }
                    return await run.isAllowed()
                }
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

    private func send(
        _ image: PageImage, of id: PhotoPage.ID, number: Int, in run: Run, _ runCount: Int,
        isAllowed: @escaping @Sendable () async -> Bool
    ) async {
        guard runCount == self.runCount else { return }
        let service = run.service()
        if stop == nil, service == nil { stop = .noService }
        guard stop == nil, let service else {
            finish(id, .waiting)
            return
        }
        do {
            let result = try await service.readPhoto(image.jpeg, page: number, isAllowed: isAllowed)
            // The person paid for this answer, so it stays also when the run was stopped.
            finish(id, .read(result.tunes))
        } catch {
            guard runCount == self.runCount else { return }
            // The API may have counted it, and then refuses the page after the last read itself.
            readsLeft = readsLeft.map { $0 + 1 }
            switch error as? ImportFailure {
            case .notAllowed:
                if stop == nil { stop = .notAllowed }
                finish(id, .waiting)
            case .freeLimit, .dailyLimit, .monthlyLimit, .notConfigured, .offline:
                if stop == nil { stop = (error as? ImportFailure).map(Stop.failure) }
                finish(id, .waiting)
            default:
                log(error, "A photo could not be read")
                finish(id, .failed)
            }
        }
    }

    private func finish(_ id: PhotoPage.ID, _ reading: PhotoPage.Reading) {
        if let index = pages.firstIndex(where: { $0.id == id }), !pages[index].isRead {
            pages[index].reading = reading
        }
        sendWaitingPages()
    }

    /// Logs only the kind of error, since its description can hold a file's name.
    private func log(_ error: any Error, _ message: StaticString) {
        let kind = error as NSError
        Self.logger.warning("\(message, privacy: .public): \(kind.domain, privacy: .public) \(kind.code)")
    }
}
