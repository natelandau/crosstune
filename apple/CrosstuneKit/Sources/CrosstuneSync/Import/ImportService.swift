import CrosstuneAPI
import CrosstuneCommands
import Foundation

/// Reads photos, texts, and playlists for an import, with an account or without one.
///
/// Each function throws an ``ImportFailure``, or `CancellationError` when its task is cancelled.
/// No other error leaves it, so nothing a person sent can reach a log through one.
public protocol ImportService: AnyObject, Sendable {
    /// How many AI reads the person has used and may use. A read under way counts as used, and is
    /// given back when the AI does not answer.
    func allowance() async throws -> ReadAllowance
    /// Reads one photo page with AI. `page` is the number that each tune on it gets.
    ///
    /// `isAllowed` says whether the person still lets the app send it to AI. It is asked as the last
    /// step before every send, also after a wait for a busy API. A no throws
    /// ``ImportFailure/notAllowed``, and uses no read.
    func readPhoto(_ jpeg: Data, page: Int, isAllowed: @escaping SendCheck.Question) async throws -> ReadResult
    /// Reads one pasted text with AI. `isAllowed` as in ``readPhoto(_:page:isAllowed:)``.
    func readText(_ text: String, isAllowed: @escaping SendCheck.Question) async throws -> ReadResult
    /// Reads one part of the playlist that `link` opens. Give no `position` for the first part, and
    /// then the ``PlaylistPart/nextPosition`` of the part before.
    func playlist(_ link: String, position: String?) async throws -> PlaylistPart
}

/// The AI reads a person has used and may use. A free person has a ``limit``, and a person with
/// Premium has ``photoPagesPerMonth``.
public struct ReadAllowance: Equatable, Sendable {
    /// Photo pages and texts together, ever.
    public var used: Int
    /// The free reads there are in total. Nil with Premium.
    public var limit: Int?
    public var photoPagesThisMonth: Int
    /// Nil on the free plan.
    public var photoPagesPerMonth: Int?
    /// Midnight UTC on the day the month's count starts again. Nil on the free plan.
    public var monthResetsOn: Date?

    public init(
        used: Int, limit: Int?, photoPagesThisMonth: Int, photoPagesPerMonth: Int?, monthResetsOn: Date?
    ) {
        self.used = used
        self.limit = limit
        self.photoPagesThisMonth = photoPagesThisMonth
        self.photoPagesPerMonth = photoPagesPerMonth
        self.monthResetsOn = monthResetsOn
    }
}

/// What an AI read found, and the allowance after it. No tunes is an answer, not a failure.
public struct ReadResult: Equatable, Sendable {
    public var tunes: [FoundTune]
    public var allowance: ReadAllowance

    public init(tunes: [FoundTune], allowance: ReadAllowance) {
        self.tunes = tunes
        self.allowance = allowance
    }
}

/// One part of a playlist.
public struct PlaylistPart: Equatable, Sendable {
    /// Given only with the first part, and not always then. Keep the name of the first part.
    public var name: String?
    public var tunes: [FoundTune]
    /// Where the next part starts, or nil after the last one.
    public var nextPosition: String?

    public init(name: String?, tunes: [FoundTune], nextPosition: String?) {
        self.name = name
        self.tunes = tunes
        self.nextPosition = nextPosition
    }
}

/// Why a photo, a text, or a playlist was not read. A screen has a message for each.
public enum ImportFailure: Error, Equatable, Sendable {
    /// The device has no network, or the API no longer accepts this build of the app.
    case offline
    /// The person does not let the app send it to AI, or no longer does. Nothing was sent.
    case notAllowed
    /// The AI declined to read it. The read counts.
    case refused
    /// The AI answered, and its answer was lost or cannot be used. The read counts.
    case unreadable
    /// No answer came from the API: it could not be reached, the connection was lost, or the time ran out
    /// on the device.
    case noResponse(isTimeout: Bool)
    /// The API answered that the AI or the music service took too long.
    case timedOut
    /// The API has no key for the AI or for the music service.
    case notConfigured
    /// The free reads are used. They never come back.
    case freeLimit
    case dailyLimit
    case monthlyLimit
    /// The playlist is private or does not exist.
    case privatePlaylist
    case other
}
