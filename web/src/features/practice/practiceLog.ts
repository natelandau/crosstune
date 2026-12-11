import type { IsolateEffect } from '../../api/vocabulary'
import { DEFAULT_PITCH_CENTS, DEFAULT_SPEED_PERCENT } from '../../ui/player/playerToolCopy'
import { AudibleSpan } from '../player/activity'

/** Audio a practice session needs before it is written. */
const PRACTICE_THRESHOLD_MS = 10_000

export interface PracticeSettings {
  speedPercent: number
  pitchCents: number
  /** The Isolate effect as it sounds, or null when the setting leaves the sound as it was. */
  isolate: IsolateEffect | null
}

/** One visit to practice that reached the threshold, timed on the injected clock. */
export interface PracticeRecord {
  recordingId: string
  startedAt: number
  durationMs: number
  loopIds: string[]
  /** The last speed other than normal that played, or normal when none did. */
  speedPercent: number
  /** The last pitch shift that played, or none when none did. */
  pitchCents: number
  /** The last Isolate effect that played, or null when Isolate never played. */
  isolate: IsolateEffect | null
}

/** A visit that closed after sounding, as it is reported. */
export interface ClosedVisit {
  recordingId: string
  durationMs: number
  usedLoops: boolean
  /** Whether the speed was played, or only set, away from normal during the visit. */
  usedSpeed: boolean
  usedPitch: boolean
  usedIsolate: boolean
}

interface OpenSession {
  recordingId: string
  settings: PracticeSettings
  span: AudibleSpan
  durationMs: number
  loopIds: Set<string>
  /** The last setting away from its default that played, or null while none has. */
  playedSpeed: number | null
  playedPitch: number | null
  playedIsolate: IsolateEffect | null
  setSpeedOff: boolean
  setPitchOff: boolean
  setIsolateOff: boolean
}

/**
 * Times one practice visit while audio plays, and the loops and the last speed, pitch, and
 * Isolate effect away from their defaults it played with. A visit that played a loop, or
 * played any time away from the default speed, pitch, or Isolate setting, is practice.
 * Practice that sounded at all, kept or not, also goes to `onClosed`.
 */
export class PracticeLog {
  #open: OpenSession | null = null

  constructor(
    private readonly now: () => number,
    private readonly write: (record: PracticeRecord) => void,
    private readonly onClosed: (visit: ClosedVisit) => void = () => {},
  ) {}

  /** Starts a visit for `recordingId`, not yet playing, at the settings the engine holds. */
  open(recordingId: string, settings: PracticeSettings): void {
    this.#open = {
      recordingId,
      settings: { ...settings },
      span: new AudibleSpan(),
      durationMs: 0,
      loopIds: new Set(),
      playedSpeed: null,
      playedPitch: null,
      playedIsolate: null,
      setSpeedOff: false,
      setPitchOff: false,
      setIsolateOff: false,
    }
  }

  playing(isPlaying: boolean): void {
    const open = this.#open
    if (!open) return
    if (isPlaying) open.span.start(this.now())
    else this.book(open, open.span.stop(this.now()))
  }

  usedLoop(id: string): void {
    this.#open?.loopIds.add(id)
  }

  setSpeed(percent: number): void {
    const open = this.#open
    if (!open || open.settings.speedPercent === percent) return
    this.book(open, open.span.take(this.now()))
    open.settings.speedPercent = percent
    if (percent !== DEFAULT_SPEED_PERCENT) open.setSpeedOff = true
  }

  setPitch(cents: number): void {
    const open = this.#open
    if (!open || open.settings.pitchCents === cents) return
    this.book(open, open.span.take(this.now()))
    open.settings.pitchCents = cents
    if (cents !== DEFAULT_PITCH_CENTS) open.setPitchOff = true
  }

  setIsolate(effect: IsolateEffect | null): void {
    const open = this.#open
    if (!open || open.settings.isolate === effect) return
    this.book(open, open.span.take(this.now()))
    open.settings.isolate = effect
    if (effect !== null) open.setIsolateOff = true
  }

  /**
   * Ends the visit. Writes a practice session and returns `'practice'` when it was practice with
   * enough audio; returns null when it was practice too short to keep, and `'play'` when it was
   * not practice, so the caller keeps the visit as an ordinary play instead.
   */
  close(): 'practice' | 'play' | null {
    const open = this.#open
    if (!open) return null
    this.playing(false)
    this.#open = null
    const playedSpeedOff = open.playedSpeed !== null
    const playedPitchOff = open.playedPitch !== null
    const playedIsolateOff = open.playedIsolate !== null
    if (open.loopIds.size === 0 && !playedSpeedOff && !playedPitchOff && !playedIsolateOff) {
      return 'play'
    }
    if (open.durationMs > 0) {
      this.onClosed({
        recordingId: open.recordingId,
        durationMs: open.durationMs,
        usedLoops: open.loopIds.size > 0,
        usedSpeed: playedSpeedOff || open.setSpeedOff,
        usedPitch: playedPitchOff || open.setPitchOff,
        usedIsolate: playedIsolateOff || open.setIsolateOff,
      })
    }
    const startedAt = open.span.startedAt
    if (startedAt === null || open.durationMs < PRACTICE_THRESHOLD_MS) return null
    this.write({
      recordingId: open.recordingId,
      startedAt,
      durationMs: open.durationMs,
      loopIds: [...open.loopIds],
      speedPercent: open.playedSpeed ?? DEFAULT_SPEED_PERCENT,
      pitchCents: open.playedPitch ?? DEFAULT_PITCH_CENTS,
      isolate: open.playedIsolate,
    })
    return 'practice'
  }

  /** Books `ms` of playing time, and notes the settings away from their defaults it played. */
  private book(open: OpenSession, ms: number): void {
    if (ms <= 0) return
    open.durationMs += ms
    const { speedPercent, pitchCents, isolate } = open.settings
    if (speedPercent !== DEFAULT_SPEED_PERCENT) open.playedSpeed = speedPercent
    if (pitchCents !== DEFAULT_PITCH_CENTS) open.playedPitch = pitchCents
    if (isolate !== null) open.playedIsolate = isolate
  }
}
