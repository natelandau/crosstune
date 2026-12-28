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
        var answersAfterCancel = false
        var askedPages: [Int] = []
        var sentPages: [Int] = []
        var sentPhotos: [Data] = []
        var sentTexts: [String] = []
        var running = 0
        var mostRunning = 0
    }

    /// Stands for the text among the pages to ``hold(_:)``.
    static let text = 0

    private let state: Mutex<State>

    /// - Parameters:
    ///   - limit: The free reads in total. Nil for Premium.
    ///   - isAllowanceKnown: False keeps a pasted text on the device, with no question.
    init(used: Int = 0, limit: Int? = 100, isAllowanceKnown: Bool = true) {
        state = Mutex(State(used: used, limit: limit, isAllowanceKnown: isAllowanceKnown))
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
    func release(_ pages: Int...) {
        state.withLock {
            $0.held.subtract(pages)
            $0.heldBeforeSend.subtract(pages)
        }
    }
    /// Lets a read that was sent give its answer also after the app cancelled it.
    func answerAfterCancel() { state.withLock { $0.answersAfterCancel = true } }
    func holdAllowance() { state.withLock { $0.isAllowanceHeld = true } }
    func releaseAllowance() { state.withLock { $0.isAllowanceHeld = false } }
    func makeAllowanceKnown() { state.withLock { $0.isAllowanceKnown = true } }

    // MARK: What was sent

    var allowanceRequests: Int { state.withLock(\.allowanceRequests) }
    /// The number of each page that the app asked to read, also when it was not sent.
    var askedPages: [Int] { state.withLock(\.askedPages) }
    /// The number of each page that was sent, in order.
    var sentPages: [Int] { state.withLock(\.sentPages) }
    var sentPhotos: [Data] { state.withLock(\.sentPhotos) }
    var sentTexts: [String] { state.withLock(\.sentTexts) }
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
        try await waitToSend(page, isAllowed: isAllowed)
        let answer = state.withLock { state in
            state.sentPages.append(page)
            state.sentPhotos.append(jpeg)
            return state.photoAnswers[page] ?? .tunes(["Tune of page \(page)"])
        }
        return try await read(page, answer: answer)
    }

    func readText(_ text: String, isAllowed: @escaping @Sendable () async -> Bool) async throws -> ReadResult {
        try await waitToSend(Self.text, isAllowed: isAllowed)
        let answer = state.withLock { state in
            state.sentTexts.append(text)
            return state.textAnswer
        }
        return try await read(Self.text, answer: answer)
    }

    func playlist(_ link: String, position: String?) async throws -> PlaylistPart { throw ImportFailure.other }

    private func waitToSend(_ page: Int, isAllowed: @Sendable () async -> Bool) async throws {
        state.withLock { $0.askedPages.append(page) }
        while state.withLock({ $0.heldBeforeSend.contains(page) }) { try await Task.sleep(for: .milliseconds(2)) }
        guard await isAllowed() else { throw ImportFailure.notAllowed }
        try Task.checkCancellation()
    }

    /// A read counts once it was sent, also when the person then left.
    private func read(_ page: Int, answer: Answer) async throws -> ReadResult {
        let isOverLimit = state.withLock { state in
            if let limit = state.limit, state.used >= limit { return true }
            if case .tunes = answer { state.used += 1 }
            state.running += 1
            state.mostRunning = max(state.mostRunning, state.running)
            return false
        }
        if isOverLimit { throw ImportFailure.freeLimit }
        defer { state.withLock { $0.running -= 1 } }
        while state.withLock({ $0.held.contains(page) }) {
            if state.withLock(\.answersAfterCancel) {
                await Task.detached { try? await Task.sleep(for: .milliseconds(2)) }.value
            } else {
                try await Task.sleep(for: .milliseconds(2))
            }
        }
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
