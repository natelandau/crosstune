import CrosstuneStore
import CrosstuneVocabulary
import Foundation

/// A practice visit that closed after sounding, as it is reported.
struct EndedVisit: Equatable, Sendable {
    let recordingID: String
    let durationMs: Int64
    let usedLoops: Bool
    /// Whether the speed was ever away from normal while the recording was on the screen.
    let usedSpeed: Bool
    let usedPitch: Bool
    let usedIsolate: Bool
}

/// Times one recording screen visit while audio plays, and keeps the loops it played and the
/// last speed, pitch, and isolate effect audio played with. A visit that played a loop, or played any time
/// away from the default speed, pitch, or isolate setting, is practice.
@MainActor
final class PracticeLog {
    /// What a closed visit turned out to be.
    enum Outcome: Equatable {
        /// Practice with enough audio, now written.
        case practice
        /// Not practice, so the caller keeps the visit as an ordinary play.
        case play
    }

    private struct Visit {
        let recordingID: String
        var speedPercent: Int
        var pitchCents: Int
        /// The isolate effect heard; nil while isolate is off.
        var isolate: Vocabulary.IsolateEffect?
        var span = AudibleSpan()
        var durationMs: Int64 = 0
        var loopIDs: [String] = []
        /// Playing time away from normal speed and pitch, and with an isolate effect on.
        var speedOffMs: Int64 = 0
        var pitchOffMs: Int64 = 0
        var isolateOnMs: Int64 = 0
        /// The last speed and pitch away from normal, and the last isolate effect, that audio
        /// played with, kept once the setting is back to normal. Normal, or nil, when none did.
        var lastSpeedPercent = PlaybackField.speed.standard
        var lastPitchCents = PlaybackField.pitch.standard
        var lastIsolate: Vocabulary.IsolateEffect?
        /// Whether a speed or pitch away from normal, or an isolate effect, was set, played or not.
        var setSpeedOff = false
        var setPitchOff = false
        var setIsolateOn = false
    }

    private let clock: @MainActor () -> SuspendingClock.Instant
    private let now: @MainActor () -> Date
    private let write: @MainActor (PracticeSession) -> Void
    private var visit: Visit?
    /// Takes each practice visit that closes having sounded, kept or not.
    var onEnd: @MainActor (EndedVisit) -> Void = { _ in }

    init(
        clock: @escaping @MainActor () -> SuspendingClock.Instant, now: @escaping @MainActor () -> Date = Date.init,
        write: @escaping @MainActor (PracticeSession) -> Void
    ) {
        self.clock = clock
        self.now = now
        self.write = write
    }

    /// Starts a visit to `recordingID`, not yet playing, at the settings the player holds.
    func open(_ recordingID: String, speedPercent: Int, pitchCents: Int, isolate: Vocabulary.IsolateEffect? = nil) {
        visit = Visit(
            recordingID: recordingID, speedPercent: speedPercent, pitchCents: pitchCents, isolate: isolate)
    }

    func playing(_ isPlaying: Bool) {
        guard visit != nil else { return }
        if isPlaying {
            visit?.span.start(at: clock(), date: now())
        } else {
            addPracticeTime(visit?.span.stop(at: clock()) ?? 0)
        }
    }

    func usedLoop(_ id: String) {
        guard visit?.loopIDs.contains(id) == false else { return }
        visit?.loopIDs.append(id)
    }

    func setSpeed(_ percent: Int) {
        guard let current = visit, current.speedPercent != percent else { return }
        addPracticeTime(visit?.span.take(at: clock()) ?? 0)
        visit?.speedPercent = percent
        if percent != PlaybackField.speed.standard { visit?.setSpeedOff = true }
    }

    func setPitch(_ cents: Int) {
        guard let current = visit, current.pitchCents != cents else { return }
        addPracticeTime(visit?.span.take(at: clock()) ?? 0)
        visit?.pitchCents = cents
        if cents != PlaybackField.pitch.standard { visit?.setPitchOff = true }
    }

    /// The isolate effect heard from now on; nil turns isolate off.
    func setIsolate(_ effect: Vocabulary.IsolateEffect?) {
        guard let current = visit, current.isolate != effect else { return }
        addPracticeTime(visit?.span.take(at: clock()) ?? 0)
        visit?.isolate = effect
        if effect != nil { visit?.setIsolateOn = true }
    }

    /// Ends the visit. Writes a practice session and returns ``Outcome/practice`` when it was
    /// practice with enough audio; returns nil when it was practice too short to keep, and
    /// ``Outcome/play`` when it was not practice. Nil with no visit open. Practice that sounded
    /// at all goes to ``onEnd``.
    @discardableResult
    func close() -> Outcome? {
        guard visit != nil else { return nil }
        playing(false)
        guard let closed = visit else { return nil }
        visit = nil
        let playedSpeedOff = closed.speedOffMs > 0
        let playedPitchOff = closed.pitchOffMs > 0
        let playedIsolateOn = closed.isolateOnMs > 0
        if closed.loopIDs.isEmpty && !playedSpeedOff && !playedPitchOff && !playedIsolateOn { return .play }
        if closed.durationMs > 0 {
            onEnd(
                EndedVisit(
                    recordingID: closed.recordingID, durationMs: closed.durationMs, usedLoops: !closed.loopIDs.isEmpty,
                    usedSpeed: playedSpeedOff || closed.setSpeedOff, usedPitch: playedPitchOff || closed.setPitchOff,
                    usedIsolate: playedIsolateOn || closed.setIsolateOn))
        }
        guard let startedAt = closed.span.startedAt, closed.durationMs >= activityThresholdMs else { return nil }
        let createdAt = Timestamp(now())
        write(
            PracticeSession(
                id: newID(at: createdAt), createdAt: createdAt, recordingID: closed.recordingID,
                startedAt: Timestamp(startedAt), durationMs: closed.durationMs,
                speedPercent: closed.lastSpeedPercent, pitchCents: closed.lastPitchCents, loopIDs: closed.loopIDs,
                isolate: closed.lastIsolate?.rawValue))
        return .practice
    }

    /// Ends the visit without writing anything.
    func drop() {
        visit = nil
    }

    /// Books `ms` of playing time to the settings in force over it.
    private func addPracticeTime(_ ms: Int64) {
        guard ms > 0, var current = visit else { return }
        current.durationMs += ms
        if current.speedPercent != PlaybackField.speed.standard {
            current.speedOffMs += ms
            current.lastSpeedPercent = current.speedPercent
        }
        if current.pitchCents != PlaybackField.pitch.standard {
            current.pitchOffMs += ms
            current.lastPitchCents = current.pitchCents
        }
        if let effect = current.isolate {
            current.isolateOnMs += ms
            current.lastIsolate = effect
        }
        visit = current
    }
}
