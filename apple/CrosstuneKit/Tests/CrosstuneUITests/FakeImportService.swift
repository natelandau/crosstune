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
        var photoAnswers: [Int: Answer] = [:]
        var textAnswer = Answer.tunes(["Read with AI"])
        var held: Set<Int> = []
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
    func release(_ pages: Int...) { state.withLock { $0.held.subtract(pages) } }

    // MARK: What was sent

    /// The number of each page that was sent, in order.
    var sentPages: [Int] { state.withLock(\.sentPages) }
    var sentPhotos: [Data] { state.withLock(\.sentPhotos) }
    var sentTexts: [String] { state.withLock(\.sentTexts) }
    var mostRunning: Int { state.withLock(\.mostRunning) }

    // MARK: ImportService

    func allowance() async throws -> ReadAllowance {
        let (isKnown, allowance) = state.withLock { ($0.isAllowanceKnown, Self.allowance($0)) }
        guard isKnown else { throw ImportFailure.other }
        return allowance
    }

    func readPhoto(_ jpeg: Data, page: Int) async throws -> ReadResult {
        let answer = state.withLock { state in
            state.sentPages.append(page)
            state.sentPhotos.append(jpeg)
            return state.photoAnswers[page] ?? .tunes(["Tune of page \(page)"])
        }
        return try await read(page, answer: answer)
    }

    func readText(_ text: String) async throws -> ReadResult {
        let answer = state.withLock { state in
            state.sentTexts.append(text)
            return state.textAnswer
        }
        return try await read(Self.text, answer: answer)
    }

    func playlist(_ link: String, position: String?) async throws -> PlaylistPart { throw ImportFailure.other }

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
