import CrosstuneCommands
import CrosstuneSync
import Foundation
import Synchronization

/// Reads photos and texts for a test, and counts them as the API does. It sends nothing.
final class FakeImportService: ImportService {
    enum Answer {
        case tunes([String])
        case failure(ImportFailure)
    }

    struct PlaylistRequest: Equatable {
        let link: String
        let position: String?
    }

    private struct State {
        var used: Int
        var limit: Int?
        var isAllowanceKnown: Bool
        var isAllowanceHeld = false
        var allowanceRequests = 0
        var photoAnswers: [Int: Answer] = [:]
        var textAnswer = Answer.tunes(["Read with AI"])
        var held: Set<Int> = []
        var heldBeforeSend: Set<Int> = []
        var toldToWait: Set<Int> = []
        var waitingPages: [Int] = []
        var askedPages: [Int] = []
        var sentPages: [Int] = []
        var sentPhotos: [Data] = []
        var sentTexts: [String] = []
        var playlistAnswers: [Result<PlaylistPart, ImportFailure>] = []
        var isPlaylistHeld = false
        var playlistRequests: [PlaylistRequest] = []
        var running = 0
        var mostRunning = 0
    }

    /// Stands for the text among the pages to ``hold(_:)``.
    static let text = 0

    private let state: Mutex<State>
    private let hasAccount: Bool

    /// - Parameters:
    ///   - limit: The free reads in total. Nil for Premium.
    ///   - isAllowanceKnown: False keeps a pasted text on the device, with no question.
    ///   - hasAccount: Whether the API counts a read as it is sent, or the device as it starts.
    init(used: Int = 0, limit: Int? = 100, isAllowanceKnown: Bool = true, hasAccount: Bool = true) {
        state = Mutex(State(used: used, limit: limit, isAllowanceKnown: isAllowanceKnown))
        self.hasAccount = hasAccount
    }

    // MARK: What the test sets

    func answer(page: Int, _ answer: Answer) { state.withLock { $0.photoAnswers[page] = answer } }
    func answerText(_ answer: Answer) { state.withLock { $0.textAnswer = answer } }
    /// Uses reads on another device.
    func use(_ reads: Int) { state.withLock { $0.used += reads } }
    /// Keeps the reads of these pages open until ``release(_:)``.
    func hold(_ pages: Int...) { state.withLock { $0.held.formUnion(pages) } }
    /// Keeps these pages waiting before they are sent, as a busy API does.
    func holdBeforeSend(_ pages: Int...) { state.withLock { $0.heldBeforeSend.formUnion(pages) } }
    /// Tells the first try of these pages to wait, as a busy API does. The next try comes only after
    /// ``release(_:)``.
    func tellToWait(_ pages: Int...) { state.withLock { $0.toldToWait.formUnion(pages) } }
    func release(_ pages: Int...) {
        state.withLock {
            $0.held.subtract(pages)
            $0.toldToWait.subtract(pages)
            $0.heldBeforeSend.subtract(pages)
        }
    }
    /// Answers the next requests for a part of a playlist, one each.
    func answerPlaylist(_ answers: [Result<PlaylistPart, ImportFailure>]) {
        state.withLock { $0.playlistAnswers = answers }
    }
    /// Keeps each part of a playlist open until ``releasePlaylist()``.
    func holdPlaylist() { state.withLock { $0.isPlaylistHeld = true } }
    func releasePlaylist() { state.withLock { $0.isPlaylistHeld = false } }
    func holdAllowance() { state.withLock { $0.isAllowanceHeld = true } }
    func releaseAllowance() { state.withLock { $0.isAllowanceHeld = false } }
    /// Changes the plan as the API knows it. Nil for Premium.
    func setLimit(_ limit: Int?) { state.withLock { $0.limit = limit } }
    func makeAllowanceKnown() { state.withLock { $0.isAllowanceKnown = true } }

    // MARK: What was sent

    var allowanceRequests: Int { state.withLock(\.allowanceRequests) }
    /// The number of each page that the app asked to read, also when it was not sent.
    var askedPages: [Int] { state.withLock(\.askedPages) }
    /// The number of each page whose first try was told to wait.
    var waitingPages: [Int] { state.withLock(\.waitingPages) }
    /// The number of each page that was sent, in order.
    var sentPages: [Int] { state.withLock(\.sentPages) }
    var sentPhotos: [Data] { state.withLock(\.sentPhotos) }
    var sentTexts: [String] { state.withLock(\.sentTexts) }
    /// Each part of a playlist that the app asked for, in order.
    var playlistRequests: [PlaylistRequest] { state.withLock(\.playlistRequests) }
    /// The reads that were sent, and have no answer and were not cancelled.
    var running: Int { state.withLock(\.running) }
    var mostRunning: Int { state.withLock(\.mostRunning) }

    // MARK: ImportService

    func allowance() async throws -> ReadAllowance {
        state.withLock { $0.allowanceRequests += 1 }
        while state.withLock(\.isAllowanceHeld) { try await Task.sleep(for: .milliseconds(2)) }
        let (isKnown, allowance) = state.withLock { ($0.isAllowanceKnown, Self.allowance($0)) }
        guard isKnown else { throw ImportFailure.other }
        return allowance
    }

    func readPhoto(
        _ jpeg: Data, page: Int, isAllowed: @escaping @Sendable () async -> Bool
    ) async throws -> ReadResult {
        try await read(page, isAllowed: isAllowed) { state in
            state.sentPages.append(page)
            state.sentPhotos.append(jpeg)
            return state.photoAnswers[page] ?? .tunes(["Tune of page \(page)"])
        }
    }

    func readText(_ text: String, isAllowed: @escaping @Sendable () async -> Bool) async throws -> ReadResult {
        try await read(Self.text, isAllowed: isAllowed) { state in
            state.sentTexts.append(text)
            return state.textAnswer
        }
    }

    func playlist(_ link: String, position: String?) async throws -> PlaylistPart {
        let answer = state.withLock { state in
            state.playlistRequests.append(PlaylistRequest(link: link, position: position))
            return state.playlistAnswers.isEmpty ? .failure(.other) : state.playlistAnswers.removeFirst()
        }
        while state.withLock(\.isPlaylistHeld) { try await Task.sleep(for: .milliseconds(2)) }
        return try answer.get()
    }

    /// `send` records what was sent, and gives its answer.
    private func read(
        _ page: Int, isAllowed: @Sendable () async -> Bool, send: @Sendable (inout State) -> Answer
    ) async throws -> ReadResult {
        state.withLock { $0.askedPages.append(page) }
        var isCounted = false
        if !hasAccount {
            try count()
            isCounted = true
        }
        do {
            while state.withLock({ $0.heldBeforeSend.contains(page) }) { try await Task.sleep(for: .milliseconds(2)) }
            if state.withLock({ $0.toldToWait.contains(page) }) {
                guard await isAllowed() else { throw ImportFailure.notAllowed }
                state.withLock { $0.waitingPages.append(page) }
                while state.withLock({ $0.toldToWait.contains(page) }) { try await Task.sleep(for: .milliseconds(2)) }
            }
            guard await isAllowed() else { throw ImportFailure.notAllowed }
            try Task.checkCancellation()
            let answer = state.withLock { send(&$0) }
            if !isCounted {
                try count()
                isCounted = true
            }
            return try await result(page, answer)
        } catch {
            // The API does not learn that the app cancelled a read, and the device does.
            let failure = error as? ImportFailure
            let isAnswered = failure == .refused || failure == .unreadable
            if isCounted, !isAnswered, failure != nil || !hasAccount { state.withLock { $0.used -= 1 } }
            throw error
        }
    }

    private func count() throws {
        let isOverLimit = state.withLock { state in
            if let limit = state.limit, state.used >= limit { return true }
            state.used += 1
            return false
        }
        if isOverLimit { throw ImportFailure.freeLimit }
    }

    private func result(_ page: Int, _ answer: Answer) async throws -> ReadResult {
        state.withLock {
            $0.running += 1
            $0.mostRunning = max($0.mostRunning, $0.running)
        }
        defer { state.withLock { $0.running -= 1 } }
        while state.withLock({ $0.held.contains(page) }) { try await Task.sleep(for: .milliseconds(2)) }
        switch answer {
        case .failure(let failure): throw failure
        case .tunes(let titles):
            return ReadResult(
                tunes: titles.map { FoundTune(title: $0, page: page == Self.text ? nil : page) },
                allowance: state.withLock { Self.allowance($0) })
        }
    }

    private static func allowance(_ state: State) -> ReadAllowance {
        let isPremium = state.limit == nil
        return ReadAllowance(
            used: state.used, limit: state.limit, photoPagesThisMonth: isPremium ? state.used : 0,
            photoPagesPerMonth: isPremium ? 300 : nil,
            monthResetsOn: isPremium ? Date(timeIntervalSince1970: 1_798_761_600) : nil)
    }
}
