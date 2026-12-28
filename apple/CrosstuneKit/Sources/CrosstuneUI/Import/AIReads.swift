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
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "import")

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

    /// Why no text can be read now, or nil when one can.
    var limitOnText: ImportFailure? { metLimits[.text] ?? limitOnFreeReads }

    private var limitOnFreeReads: ImportFailure? {
        guard freeReadsLeft == 0 else { return nil }
        // The API gives no reads at all while it has no AI.
        return allowance?.limit == 0 ? .notConfigured : .freeLimit
    }

    /// Asks the API again. The first answer can take a while, since it wakes the API. A failure
    /// leaves the numbers unknown.
    func load(from service: (any ImportService)?) async {
        loadCount += 1
        let load = loadCount
        var found: ReadAllowance?
        do {
            found = try await service?.allowance()
        } catch {
            let kind = error as NSError
            Self.logger.warning(
                "The AI reads left are not known: \(kind.domain, privacy: .public) \(kind.code)")
        }
        guard load == loadCount else { return }
        allowance = found
        guard found != nil else { return }
        // The new numbers say these themselves, also once the person has Premium.
        metLimits = metLimits.filter { $0.value != .freeLimit && $0.value != .monthlyLimit }
    }

    /// Gives the allowance, and asks for it first when it is not known. Nil when no answer came
    /// `within` the time.
    func allowance(within time: Duration, from service: any ImportService) async -> ReadAllowance? {
        if let allowance { return allowance }
        let load = Task { await self.load(from: service) }
        let timer = Task {
            // Cancelled once the answer is there.
            guard (try? await Task.sleep(for: time)) != nil else { return }
            load.cancel()
        }
        await load.value
        timer.cancel()
        return allowance
    }

    /// Remembers what a read of `kind` met.
    func meet(_ failure: ImportFailure, reading kind: AIReadKind) {
        switch failure {
        case .freeLimit, .notConfigured: metLimits = [.photos: failure, .text: failure]
        case .dailyLimit, .monthlyLimit: metLimits[kind] = failure
        case .offline, .refused, .timedOut, .privatePlaylist, .other: break
        }
    }
}
