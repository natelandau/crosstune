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
    /// The limits that a read met, which the allowance does not always show.
    private var metLimits: [AIReadKind: ImportFailure] = [:]
    private var loadCount = 0
    /// The last load, until it ends.
    private var loading: Task<Void, Never>?
    /// Called when new numbers have come, whoever asked for them.
    @ObservationIgnored var didLoad: (() -> Void)?
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "import")

    /// Whether newer numbers are on their way.
    var isLoading: Bool { loading != nil }

    /// The free reads left. Nil with Premium, and while the number is not known.
    var freeReadsLeft: Int? {
        guard let allowance, let limit = allowance.limit else { return nil }
        return max(0, limit - allowance.used)
    }

    /// The photos that can still be read, or nil when that is not known.
    var photosLeft: Int? {
        if let freeReadsLeft { return freeReadsLeft }
        guard let allowance, let perMonth = allowance.photoPagesPerMonth else { return nil }
        return max(0, perMonth - allowance.photoPagesThisMonth)
    }

    /// Why no photo can be read now, or nil when one can.
    var limitOnPhotos: ImportFailure? {
        if let limit = metLimits[.photos] ?? limitOnFreeReads { return limit }
        guard let perMonth = allowance?.photoPagesPerMonth, photosLeft == 0 else { return nil }
        return perMonth == 0 ? .notConfigured : .monthlyLimit
    }

    /// The limit on photos that new numbers cannot lift, or nil when there is none.
    var lastingLimitOnPhotos: ImportFailure? {
        metLimits[.photos].flatMap { Self.isShownByAllowance($0) ? nil : $0 }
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

    /// Asks the API again. The first answer can take a while, since it wakes the API. A failure
    /// leaves the numbers unknown.
    func load(from service: (any ImportService)?) async { await startLoad(from: service).value }

    @discardableResult
    func startLoad(from service: (any ImportService)?) -> Task<Void, Never> {
        loadCount += 1
        let load = loadCount
        let task = Task { await finish(load, from: service) }
        loading = task
        return task
    }

    private func finish(_ load: Int, from service: (any ImportService)?) async {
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
        // The new numbers say these themselves, also once the person has Premium.
        metLimits = metLimits.filter { !Self.isShownByAllowance($0.value) }
        didLoad?()
    }

    /// Gives the allowance. When it is not known, waits for the answer that is on its way, or asks for
    /// one. Nil when none came `within` the time, and then the answer is still used once it comes.
    func allowance(within time: Duration, from service: any ImportService) async -> ReadAllowance? {
        if let allowance { return allowance }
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

    /// Remembers what a read of `kind` met.
    func meet(_ failure: ImportFailure, reading kind: AIReadKind) {
        switch failure {
        case .freeLimit, .notConfigured: metLimits = [.photos: failure, .text: failure]
        case .dailyLimit, .monthlyLimit: metLimits[kind] = failure
        case .offline, .notAllowed, .refused, .unreadable, .timedOut, .privatePlaylist, .other: break
        }
    }
}
