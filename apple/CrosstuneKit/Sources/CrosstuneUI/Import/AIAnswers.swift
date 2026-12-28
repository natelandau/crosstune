import CrosstuneCommands
import CrosstuneStore
import Foundation
import Synchronization
import os

/// The answers of one account to whether AI may read its photos and texts.
///
/// The import and Settings both give an answer, and the last press wins. So every press goes through
/// here, and its write starts only once the one before it has ended.
final class AIAnswers: Sendable {
    /// A yes that is stored, and can be taken back.
    struct Yes: Sendable {
        fileprivate let stored: StoredAIYes
        /// How many answers Settings had stored before this yes.
        fileprivate let settingsAnswerCount: Int
    }

    private struct State {
        var lastWrite: Task<Void, Never>?
        /// A yes that could not be taken back. The store still holds it, so nothing may be sent.
        var yesToTakeBack: StoredAIYes?
        var settingsAnswerCount = 0
    }

    /// By the folder of the store, as the same account can open its store again.
    private static let all = Mutex<[URL: AIAnswers]>([:])
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "import")

    private let state = Mutex(State())

    static func of(_ store: CrosstuneStore) -> AIAnswers {
        all.withLock { all in
            if let answers = all[store.folder] { return answers }
            let answers = AIAnswers()
            all[store.folder] = answers
            return answers
        }
    }

    /// Stores a yes for one kind. It fails while an earlier yes cannot be taken back, as that one would
    /// look like an answer that the person gave before.
    func allow(_ kind: AIReadKind, in store: CrosstuneStore) -> Task<Yes, any Error> {
        write { [self] in
            try await takeBackUnsaved(in: store)
            let stored = try await Commands(store: store).allowAI(clerkUserID: store.userID, kind: kind)
            return Yes(stored: stored, settingsAnswerCount: state.withLock(\.settingsAnswerCount))
        }
    }

    /// Takes back a yes that can still be on its way to the store. An answer from Settings that came after
    /// it stays.
    ///
    /// One that fails is tried again before anything is sent, for as long as the app runs.
    @discardableResult
    func takeBack(_ yes: Task<Yes, any Error>, in store: CrosstuneStore) -> Task<Void, any Error> {
        write { [self] in
            guard case .success(let yes) = await yes.result else { return }
            state.withLock { state in
                if state.settingsAnswerCount == yes.settingsAnswerCount { state.yesToTakeBack = yes.stored }
            }
            try await takeBackUnsaved(in: store)
        }
    }

    /// Stores the answer that the switch in Settings gives, for photos and for texts.
    func set(_ isAllowed: Bool, in store: CrosstuneStore) -> Task<Void, any Error> {
        write { [self] in
            try await store.write { writer in
                try writer.setAIAllowed(clerkUserID: store.userID, allowed: isAllowed)
            }
            state.withLock { state in
                state.settingsAnswerCount += 1
                state.yesToTakeBack = nil
            }
        }
    }

    /// Tries again to take back a yes, when the last try failed. Call it when an import opens.
    @discardableResult
    func retryTakeBack(in store: CrosstuneStore) -> Task<Void, any Error> {
        write { [self] in try await takeBackUnsaved(in: store) }
    }

    /// Reads the stored answer, once every press before now is stored. An answer that cannot be read is no,
    /// and so is a yes that could not be taken back.
    func isGiven(for kind: AIReadKind, in store: CrosstuneStore) async -> Bool {
        guard case .success = await retryTakeBack(in: store).result else { return false }
        let id = settingsID(clerkUserID: store.userID)
        do {
            return try await store.read { db in storedAIAllowed(try UserSettings.fetchOne(db, key: id), kind: kind) }
        } catch {
            Self.log(error, "The answer about AI could not be read")
            return false
        }
    }

    private func takeBackUnsaved(in store: CrosstuneStore) async throws {
        guard let yes = state.withLock(\.yesToTakeBack) else { return }
        do {
            try await Commands(store: store).withdrawAIYes(yes, clerkUserID: store.userID)
        } catch {
            Self.log(error, "The yes about AI could not be taken back")
            throw error
        }
        state.withLock { $0.yesToTakeBack = nil }
    }

    /// Starts `work` after every write before it. It is never cancelled, since a cancelled write does not
    /// say whether it was stored.
    private func write<Value: Sendable>(
        _ work: @escaping @Sendable () async throws -> Value
    ) -> Task<Value, any Error> {
        state.withLock { state in
            let earlier = state.lastWrite
            let task = Task.detached {
                await earlier?.value
                return try await work()
            }
            state.lastWrite = Task.detached { _ = await task.result }
            return task
        }
    }

    private static func log(_ error: any Error, _ message: StaticString) {
        let kind = error as NSError
        logger.error("\(message, privacy: .public): \(kind.domain, privacy: .public) \(kind.code)")
    }
}
