import CrosstuneAnalytics
import CrosstuneStore
import CrosstuneVocabulary
import Foundation

/// Audible time a play needs, unless the item itself is shorter, and the audio a practice
/// session needs.
let activityThresholdMs: Int64 = 10_000

/// How long `lengthMs` of audio takes to hear at `speedPercent`, so "the whole item" means the
/// whole item at any speed.
func heardLengthMs(_ lengthMs: Int64, speedPercent: Int) -> Int64 {
    guard speedPercent > 0 else { return lengthMs }
    return Int64((Double(lengthMs) * 100 / Double(speedPercent)).rounded())
}

/// Where a play was asked for, as the API's play context names it.
public enum PlayOrigin: Hashable, Sendable {
    /// A recording's or a link's own row.
    case row
    /// A list's row or the list playing as a playlist.
    case list(id: String)
    /// The player bar, or anything that loads without naming where.
    case dock
    /// The recording screen, while it is open.
    case recordingScreen
    /// A tune page's sources played in turn.
    case tune(id: String)

    var context: Vocabulary.PlayContext {
        switch self {
        case .row: .row
        case .list: .list
        case .dock: .dock
        case .recordingScreen: .recordingScreen
        case .tune: .tune
        }
    }

    var listID: String? {
        guard case .list(let id) = self else { return nil }
        return id
    }

    /// The list or tune page a queue played from, nil for any other origin.
    var queueSource: QueueSource? {
        switch self {
        case .list(let id): .list(id: id)
        case .tune(let id): .tune(id: id)
        case .row, .dock, .recordingScreen: nil
        }
    }
}

/// What a play is of: one of the musician's recordings or a link.
struct PlaySubject: Hashable, Sendable {
    let kind: PlayerItem.Kind
    let id: String
}

/// The tune a play reports under.
enum ReportedTune: Equatable, Sendable {
    /// The loaded item's row says: its tune, or nil when it is unfiled.
    case known(String?)
    /// Read from the store as the play is reported.
    case lookUp

    /// The tune `item`'s row names, when the item carries its row.
    init(_ item: PlayerItem) {
        switch item.kind {
        case .recording: self = item.recording.map { .known($0.tuneID) } ?? .lookUp
        case .link: self = item.link.map { .known($0.tuneID) } ?? .lookUp
        }
    }
}

/// How a play is reported: where it started, whether a list played it, what started it, what
/// it is, and its tune.
struct PlayAttribution: Equatable, Sendable {
    var source: ActionSource
    var queue: CrosstuneAnalytics.PlaybackQueue
    var trigger: PlaybackTrigger
    var kind: PlaybackKind
    /// A link's service; nil for a recording.
    var service: LinkService?
    var tune: ReportedTune

    init(
        source: ActionSource, queue: CrosstuneAnalytics.PlaybackQueue, trigger: PlaybackTrigger, kind: PlaybackKind,
        service: LinkService?, tune: ReportedTune
    ) {
        self.source = source
        self.queue = queue
        self.trigger = trigger
        self.kind = kind
        self.service = service
        self.tune = tune
    }

    /// `item` played as `queue` asked, from `source`.
    init(_ item: PlayerItem, source: ActionSource, queue: CrosstuneAnalytics.PlaybackQueue, trigger: PlaybackTrigger) {
        self.init(
            source: source, queue: queue, trigger: trigger, kind: PlaybackKind(item),
            service: item.link.map { LinkService(provider: $0.provider) }, tune: ReportedTune(item))
    }

    /// `item` played by a queue from `origin`, as `trigger` started it: one of a tune page's
    /// sources, or a list's tune, which an origin that names neither is taken for.
    init(queued item: PlayerItem, from origin: PlayOrigin, trigger: PlaybackTrigger) {
        guard let source = origin.queueSource else {
            self.init(item, source: .list, queue: .playlist, trigger: trigger)
            return
        }
        self.init(item, source: source.analyticsSource, queue: source.analyticsQueue, trigger: trigger)
    }
}

extension PlaybackKind {
    /// What `item` is. A recording without its row reads as one made with the microphone, the commonest kind.
    init(_ item: PlayerItem) {
        switch item.kind {
        case .link: self = .link
        case .recording: self = item.recording.map { PlaybackKind(RecordingOrigin($0)) } ?? .recorded
        }
    }
}

/// A play that closed after sounding, as it is reported.
struct ReportedPlay: Equatable, Sendable {
    let subject: PlaySubject
    let origin: PlayOrigin
    let attribution: PlayAttribution
    let listenedMs: Int64
    /// The item's playing length, 0 when it was never known.
    let lengthMs: Int64
    let endedBy: PlaybackEnd
    /// Whether a command from outside the app acted on the play.
    let systemControlled: Bool
}

/// How a play ended, as its row is decided.
enum PlayEnd: String, Sendable {
    /// It reached its end.
    case ended
    /// It stopped, or a new play that is not a skip replaced it.
    case stop
    /// The queue's next, previous, or a jump moved on from it.
    case skip
    /// A link that has just started or opened, with nothing to measure.
    case start
}

/// A play as its row is decided.
struct EndedPlay: Equatable, Sendable {
    let kind: PlayerItem.Kind
    /// False for a link the app cannot time: one in its embed or opened in its own app.
    let timed: Bool
    let listenedMs: Int64
    /// Nil while unknown.
    let lengthMs: Int64?
    let end: PlayEnd
    /// The play restarts the item that played just before it: repeat one, or previous
    /// restarting it.
    let restartsPrevious: Bool
    let openedExternally: Bool
    /// A link's stored service; nil for a recording.
    let service: String?
}

/// The fields of a play's row that say how it played.
struct PlayRowFields: Equatable, Sendable {
    let listenedMs: Int64
    let timed: Bool
    let skipped: Bool
    let repeated: Bool
    let openedExternally: Bool
    let service: String?
}

/// How a new play follows the play under way, for the play history.
public struct PlayTransition: Equatable, Sendable {
    /// The queue's next, previous to another item, or a jump ends the play under way, which then
    /// counts at any length it sounded.
    public var skipsPlayUnderWay: Bool
    /// The new play replays the item that played just before it: repeat one, or previous
    /// restarting it.
    public var restartsPrevious: Bool

    public init(skipsPlayUnderWay: Bool = false, restartsPrevious: Bool = false) {
        self.skipsPlayUnderWay = skipsPlayUnderWay
        self.restartsPrevious = restartsPrevious
    }
}

/// Time while something plays, measured on a clock the caller reads that stops while the device
/// sleeps.
struct AudibleSpan {
    /// When it first started playing, or nil if it never has.
    private(set) var startedAt: Date?
    private var since: SuspendingClock.Instant?

    var isTiming: Bool { since != nil }

    /// Starts timing at `instant`, which is `date` on the wall clock; does nothing while timing.
    mutating func start(at instant: SuspendingClock.Instant, date: Date) {
        guard since == nil else { return }
        since = instant
        if startedAt == nil { startedAt = date }
    }

    /// The milliseconds since the last start or take, timing on from `instant`; 0 while stopped.
    mutating func take(at instant: SuspendingClock.Instant) -> Int64 {
        guard let since else { return 0 }
        self.since = instant
        return since.duration(to: instant).milliseconds
    }

    /// The milliseconds since the last start or take, and stops timing.
    mutating func stop(at instant: SuspendingClock.Instant) -> Int64 {
        let ms = take(at: instant)
        since = nil
        return ms
    }
}

/// Times one item at a time by wall-clock time while it plays, at any speed, and writes it as a
/// play when it ends having met the threshold (10 seconds, or the whole item when it is shorter)
/// or when the queue skips it. A link the app cannot time is written once, as it starts. Every
/// play that sounded at all, written or not, also goes to ``onEnd``.
@MainActor
final class PlayLog {
    private struct Open {
        let subject: PlaySubject
        let origin: PlayOrigin
        let attribution: PlayAttribution
        var lengthMs: Int64
        let service: String?
        let restartsPrevious: Bool
        /// Cleared once the play turns out to be a link the app cannot time, which is then
        /// written at once.
        var timed = true
        /// Whether the play was written as it started, as a link the app cannot time is. A start
        /// written once is not written again.
        var startWritten = false
        var span = AudibleSpan()
        var listenedMs: Int64 = 0
        var systemControlled = false
    }

    private let clock: @MainActor () -> SuspendingClock.Instant
    private let now: @MainActor () -> Date
    private let write: @MainActor (PlayEvent) -> Void
    private var open: Open?
    /// Takes each play that closes having sounded.
    var onEnd: @MainActor (ReportedPlay) -> Void = { _ in }

    /// - Parameters:
    ///   - clock: Measures audible time.
    ///   - now: The wall clock a play's start and creation are stamped with.
    ///   - write: Takes each play that met the threshold.
    init(
        clock: @escaping @MainActor () -> SuspendingClock.Instant, now: @escaping @MainActor () -> Date = Date.init,
        write: @escaping @MainActor (PlayEvent) -> Void
    ) {
        self.clock = clock
        self.now = now
        self.write = write
    }

    /// What the open play is of.
    var current: PlaySubject? { open?.subject }
    /// Where the open play was asked for.
    var origin: PlayOrigin? { open?.origin }
    /// How the open play is reported.
    var attribution: PlayAttribution? { open?.attribution }
    /// Whether the open play is being timed as playing.
    var isTiming: Bool { open?.span.isTiming ?? false }

    /// Decides whether an ended play is written, and the fields its row takes. A timed play
    /// that is skipped is written at any length; any other at the threshold. A play the app
    /// cannot time is written only at its start.
    nonisolated static func decideRow(_ play: EndedPlay) -> PlayRowFields? {
        let service = play.kind == .link ? play.service : nil
        guard play.timed else {
            guard play.end == .start else { return nil }
            return PlayRowFields(
                listenedMs: 0, timed: false, skipped: false, repeated: play.restartsPrevious,
                openedExternally: play.openedExternally, service: service)
        }
        let skipped = play.end == .skip
        if !skipped {
            let needed = play.lengthMs.map { min(activityThresholdMs, $0) } ?? activityThresholdMs
            guard play.listenedMs > 0, play.listenedMs >= needed else { return nil }
        }
        return PlayRowFields(
            listenedMs: play.listenedMs, timed: true, skipped: skipped, repeated: play.restartsPrevious,
            openedExternally: false, service: service)
    }

    /// Ends any open play, as a skip when `transition` says the queue moved on from it, then opens one
    /// for `subject`, not yet playing. `service` is a link's stored service.
    func start(
        _ subject: PlaySubject, origin: PlayOrigin, attribution: PlayAttribution, lengthMs: Int64 = 0,
        service: String? = nil, following transition: PlayTransition = PlayTransition()
    ) {
        end(.skipped, skipped: transition.skipsPlayUnderWay)
        open = Open(
            subject: subject, origin: origin, attribution: attribution, lengthMs: lengthMs, service: service,
            restartsPrevious: transition.restartsPrevious)
    }

    /// The open play is a link the app cannot time, which has started: it is written now, once,
    /// and nothing it does later is written. A play already timed while it played stays timed.
    func startedUntimed() {
        guard let started = open, !started.startWritten, started.span.startedAt == nil else { return }
        open?.timed = false
        open?.startWritten = true
        let play = EndedPlay(
            kind: started.subject.kind, timed: false, listenedMs: 0, lengthMs: nil, end: .start,
            restartsPrevious: started.restartsPrevious, openedExternally: false, service: started.service)
        guard let row = Self.decideRow(play) else { return }
        record(row, of: started.subject, from: started.origin, startedAt: now())
    }

    /// Writes link `linkID`, with stored service `service`, as opened in its own app or site
    /// from `origin`. The open play, if any, carries on.
    func openedExternally(linkID: String, origin: PlayOrigin, service: String) {
        let play = EndedPlay(
            kind: .link, timed: false, listenedMs: 0, lengthMs: nil, end: .start, restartsPrevious: false,
            openedExternally: true, service: service)
        guard let row = Self.decideRow(play) else { return }
        record(row, of: PlaySubject(kind: .link, id: linkID), from: origin, startedAt: now())
    }

    /// Notes that a command from outside the app acted on the open play.
    func markSystemControlled() {
        open?.systemControlled = true
    }

    /// The item's playing length as heard at the current speed, once the player knows it.
    func setLength(_ lengthMs: Int64) {
        open?.lengthMs = lengthMs
    }

    func playing(_ isPlaying: Bool) {
        guard open != nil else { return }
        if isPlaying {
            open?.span.start(at: clock(), date: now())
        } else {
            let ms = open?.span.stop(at: clock()) ?? 0
            open?.listenedMs += ms
        }
    }

    /// Writes the open play if it met the threshold or `skipped` says the queue moved on from
    /// it, reports it if it sounded, and closes it. A play with no audible time is never written.
    func end(_ endedBy: PlaybackEnd, skipped: Bool = false) {
        guard open != nil else { return }
        playing(false)
        guard let ended = open else { return }
        open = nil
        if ended.listenedMs > 0 {
            onEnd(
                ReportedPlay(
                    subject: ended.subject, origin: ended.origin, attribution: ended.attribution,
                    listenedMs: ended.listenedMs, lengthMs: ended.lengthMs, endedBy: endedBy,
                    systemControlled: ended.systemControlled))
        }
        guard let startedAt = ended.span.startedAt, ended.listenedMs > 0 else { return }
        let play = EndedPlay(
            kind: ended.subject.kind, timed: ended.timed, listenedMs: ended.listenedMs,
            lengthMs: ended.lengthMs > 0 ? ended.lengthMs : nil,
            end: skipped ? .skip : endedBy == .finished ? .ended : .stop, restartsPrevious: ended.restartsPrevious,
            openedExternally: false, service: ended.service)
        guard let row = Self.decideRow(play) else { return }
        record(row, of: ended.subject, from: ended.origin, startedAt: startedAt)
    }

    /// Ends the open play, at the item's end unless `endedBy` says otherwise, and opens a fresh
    /// one for the same item, origin, and attribution, not yet playing.
    func flush(_ endedBy: PlaybackEnd = .finished) {
        guard let flushed = open else { return }
        end(endedBy)
        open = Open(
            subject: flushed.subject, origin: flushed.origin, attribution: flushed.attribution,
            lengthMs: flushed.lengthMs, service: flushed.service, restartsPrevious: false, timed: flushed.timed,
            startWritten: flushed.startWritten)
    }

    /// Ends the open play as `endedBy` says and opens a fresh one, as ``flush(_:)`` does, for an
    /// item whose next start is a play of its own: a link the app cannot time is written again
    /// as it starts.
    func flushForNewStart(_ endedBy: PlaybackEnd) {
        flush(endedBy)
        open?.startWritten = false
    }

    /// The queue's previous restarted the open play's item from its start: the play ends as
    /// stopped, by the threshold, and the replay is a fresh play of the same item, marked
    /// repeated, reported as started by previous, timed on if it was playing.
    func restart() {
        guard let restarted = open else { return }
        let wasTiming = restarted.span.isTiming
        end(.skipped)
        var attribution = restarted.attribution
        attribution.trigger = .previous
        open = Open(
            subject: restarted.subject, origin: restarted.origin, attribution: attribution,
            lengthMs: restarted.lengthMs, service: restarted.service, restartsPrevious: true,
            timed: restarted.timed, startWritten: restarted.startWritten)
        if wasTiming { playing(true) }
    }

    /// Closes the open play without writing it.
    func drop() {
        open = nil
    }

    private func record(_ row: PlayRowFields, of subject: PlaySubject, from origin: PlayOrigin, startedAt: Date) {
        let createdAt = Timestamp(now())
        write(
            PlayEvent(
                id: newID(at: createdAt), createdAt: createdAt, context: origin.context.rawValue,
                startedAt: Timestamp(startedAt), listenedMs: row.listenedMs,
                recordingID: subject.kind == .recording ? subject.id : nil,
                linkID: subject.kind == .link ? subject.id : nil, listID: origin.listID, timed: row.timed,
                skipped: row.skipped, repeated: row.repeated, openedExternally: row.openedExternally,
                service: row.service))
    }
}

extension Duration {
    /// Whole milliseconds, rounded toward zero.
    var milliseconds: Int64 {
        let (seconds, attoseconds) = components
        return seconds * 1000 + attoseconds / 1_000_000_000_000_000
    }
}
