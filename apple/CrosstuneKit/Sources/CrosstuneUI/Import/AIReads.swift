import CrosstuneCommands
import CrosstuneSync
import Foundation
import Observation
import os

/// How many AI reads the person has left, and what stops them from reading more.
@MainActor
@Observable
final class AIReads {
    /// What the API said last. Nil while that is not known.
    private(set) var allowance: ReadAllowance?
    /// The last answer of the API that no read of this import was out for. The reads since then are
    /// counted on top of it.
    private var settledAllowance: ReadAllowance?
    /// The reads that wait for their answer. The API counts a read as soon as it is sent.
    private var readsOut: [AIReadKind: Int] = [:]
    /// The reads that used one of the person's reads since ``settledAllowance``.
    private var readsUsed: [AIReadKind: Int] = [:]
    /// Changes each time a read starts or ends.
    private var readChanges = 0

    /// The reads of this import as a load began, when none was out.
    private struct LoadStart {
        let readChanges: Int
        let readsUsed: [AIReadKind: Int]
    }
    /// The limits that a read met, which the allowance does not always show.
    private var metLimits: [AIReadKind: ImportFailure] = [:]
    private var loadCount = 0
    /// The last load, until it ends.
    private var loading: Task<Void, Never>?
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "import")

    /// Whether newer numbers are on their way.
    var isLoading: Bool { loading != nil }

    /// The free reads left. Nil with Premium, and while the number is not known.
    var freeReadsLeft: Int? {
        guard let allowance, let limit = allowance.limit else { return nil }
        return max(0, limit - used(\.used, of: allowance, by: [.photos, .text]))
    }

    /// The photos that can still be read, or nil when that is not known.
    var photosLeft: Int? {
        if let freeReadsLeft { return freeReadsLeft }
        guard let allowance, let perMonth = allowance.photoPagesPerMonth else { return nil }
        return max(0, perMonth - used(\.photoPagesThisMonth, of: allowance, by: [.photos]))
    }

    /// What the API said, or what this import knows to be more: a number that was asked for while a read
    /// went out can be without that read.
    private func used(
        _ number: KeyPath<ReadAllowance, Int>, of allowance: ReadAllowance, by kinds: [AIReadKind]
    ) -> Int {
        guard let settledAllowance else { return allowance[keyPath: number] }
        let since = kinds.reduce(0) { $0 + readsOut[$1, default: 0] + readsUsed[$1, default: 0] }
        return max(allowance[keyPath: number], settledAllowance[keyPath: number] + since)
    }

    /// Why no photo can be read now, or nil when one can.
    var limitOnPhotos: ImportFailure? { metLimits[.photos] ?? countedLimitOnPhotos }

    /// The limit on photos that the numbers show.
    private var countedLimitOnPhotos: ImportFailure? {
        if let limitOnFreeReads { return limitOnFreeReads }
        guard let perMonth = allowance?.photoPagesPerMonth, photosLeft == 0 else { return nil }
        return perMonth == 0 ? .notConfigured : .monthlyLimit
    }

    /// The limit on photos that new numbers cannot lift, or nil when there is none.
    var lastingLimitOnPhotos: ImportFailure? {
        metLimits[.photos].flatMap { Self.isShownByAllowance($0) ? nil : $0 }
    }

    /// Whether it is worth to send a photo. The API alone knows when a limit such as the one of a day is
    /// over, so a photo that met it can be sent again.
    var canTryPhotos: Bool { countedLimitOnPhotos == nil && (limitOnPhotos == nil || lastingLimitOnPhotos != nil) }

    /// Forgets the limit that only a new read can show to be over. A photo that still meets it sets it
    /// again.
    func forgetLastingLimitOnPhotos() {
        if lastingLimitOnPhotos != nil { metLimits[.photos] = nil }
    }

    private static func isShownByAllowance(_ limit: ImportFailure) -> Bool {
        limit == .freeLimit || limit == .monthlyLimit
    }

    /// Why no text can be read now, or nil when one can.
    var limitOnText: ImportFailure? { metLimits[.text] ?? limitOnFreeReads }

    private var limitOnFreeReads: ImportFailure? {
        guard freeReadsLeft == 0 else { return nil }
        // The API gives no reads at all while it has no AI.
        return allowance?.limit == 0 ? .notConfigured : .freeLimit
    }

    // MARK: Reads of this import

    /// Counts a read that goes out. End it with ``readDidEnd(_:isUsed:)``.
    func readDidStart(_ kind: AIReadKind) {
        readsOut[kind, default: 0] += 1
        readChanges += 1
    }

    /// Counts the end of a read. `isUsed` says that it used one of the person's reads.
    func readDidEnd(_ kind: AIReadKind, isUsed: Bool) {
        readsOut[kind, default: 0] -= 1
        if isUsed { readsUsed[kind, default: 0] += 1 }
        readChanges += 1
    }

    /// Asks the API again. The first answer can take a while, since it wakes the API. A failure
    /// leaves the numbers unknown.
    func load(from service: (any ImportService)?) async { await startLoad(from: service).value }

    @discardableResult
    func startLoad(from service: (any ImportService)?) -> Task<Void, Never> {
        loadCount += 1
        let load = loadCount
        let isSettled = readsOut.values.allSatisfy { $0 == 0 }
        let start = isSettled ? LoadStart(readChanges: readChanges, readsUsed: readsUsed) : nil
        let task = Task { await finish(load, from: service, settledAt: start) }
        loading = task
        return task
    }

    /// `start` is nil when a read was out as the load began.
    private func finish(_ load: Int, from service: (any ImportService)?, settledAt start: LoadStart?) async {
        var found: ReadAllowance?
        do {
            found = try await service?.allowance()
        } catch {
            let kind = error as NSError
            Self.logger.warning(
                "The AI reads left are not known: \(kind.domain, privacy: .public) \(kind.code)")
        }
        guard load == loadCount else { return }
        loading = nil
        allowance = found
        guard found != nil else { return }
        // A first answer is what the later reads are counted on, also when one went out meanwhile.
        if let start, start.readChanges == readChanges || settledAllowance == nil {
            settledAllowance = found
            readsUsed.merge(start.readsUsed) { now, before in now - before }
        }
        // The new numbers say these themselves, also once the person has Premium.
        metLimits = metLimits.filter { !Self.isShownByAllowance($0.value) }
    }

    /// Gives the allowance. When it is not known, waits for the answer that is on its way, or asks for
    /// one. Nil when none came `within` the time, and then the answer is still used once it comes.
    /// `isOutdated` says to wait for newer numbers that are on their way, for as long.
    func allowance(
        within time: Duration, from service: any ImportService, isOutdated: Bool = false
    ) async -> ReadAllowance? {
        if let allowance, !isOutdated || !isLoading { return allowance }
        if loading == nil { startLoad(from: service) }
        let (end, endWait) = AsyncStream.makeStream(of: Void.self)
        let answer = Task {
            // A newer load takes the place of an older one.
            while let loading { _ = await loading.value }
            endWait.finish()
        }
        let timer = Task {
            // Cancelled once the answer is there.
            try? await Task.sleep(for: time)
            endWait.finish()
        }
        for await _ in end {}
        timer.cancel()
        answer.cancel()
        return allowance
    }

    /// Remembers what a read of `kind` met. The allowance does not show every limit on texts, and
    /// nothing says when such a one is over, so the API refuses each text itself, at no cost.
    func meet(_ failure: ImportFailure, reading kind: AIReadKind) {
        switch failure {
        case .freeLimit: metLimits = [.photos: failure, .text: failure]
        case .monthlyLimit: metLimits[kind] = failure
        case .notConfigured: metLimits[.photos] = failure
        case .dailyLimit: if kind == .photos { metLimits[kind] = failure }
        case .offline, .notAllowed, .refused, .unreadable, .timedOut, .privatePlaylist, .other: break
        }
    }
}

extension ImportFailure {
    /// Whether the read used one of the person's reads although it gave nothing.
    var usesRead: Bool {
        switch self {
        case .refused, .unreadable: true
        case .freeLimit, .dailyLimit, .monthlyLimit, .notConfigured, .notAllowed, .offline, .timedOut,
            .privatePlaylist, .other:
            false
        }
    }
}
