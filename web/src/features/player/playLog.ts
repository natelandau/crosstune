import type { EndedBy, Queue, Source, Trigger } from '../../usage/events'
import type { PlayContext, Provider } from '../../api/vocabulary'
import { AudibleSpan } from './activity'

/** Audible time a play needs, unless the item itself is shorter or it is skipped. */
const PLAY_THRESHOLD_MS = 10_000

/** How a play reports to analytics: the surface that started it and whether a list did. */
export interface PlayAttribution {
  source: Source
  queue: Queue
  trigger: Trigger
}

/** Where a play was asked for. */
export type PlayOrigin = {
  /** Only reported, never stored, so the API's play contexts stay as they are. */
  report?: PlayAttribution
} & (
  | { context: Exclude<PlayContext, 'tune'>; listId?: string; tuneId?: never }
  /** A play from a tune page's queue, of tune `tuneId`. */
  | { context: 'tune'; tuneId: string; listId?: never }
)

/** How a new play follows the play under way, for the play history. */
export interface PlayTransition {
  /** The queue's next, previous to another item, or a jump ends the play under way, which then
   * counts at any length it sounded. */
  skipsPlayUnderWay?: boolean
  /** The new play replays the item that played just before it: repeat one, or previous
   * restarting it. */
  restartsPrevious?: boolean
}

/** A play that follows the one under way as any play does. */
export const NO_TRANSITION: PlayTransition = {}

/** A one-off play started by a tap on `source`. */
export function tappedFrom(source: Source): PlayAttribution {
  return { source, queue: 'single', trigger: 'chosen' }
}

/** A play started on a recording's own page, its Play or practice's. */
export const RECORDING_SCREEN_ORIGIN: PlayOrigin = {
  context: 'recording_screen',
  report: tappedFrom('recording'),
}
/** A play from a recording or link row on a tune's page. */
export const TUNE_ROW_ORIGIN: PlayOrigin = { context: 'row', report: tappedFrom('tune') }
/** A play from a row of the Recordings list. */
export const RECORDINGS_ROW_ORIGIN: PlayOrigin = {
  context: 'row',
  report: tappedFrom('recordings'),
}
/** A play from a row of a place open on the recordings map. */
export const RECORDINGS_MAP_ROW_ORIGIN: PlayOrigin = {
  context: 'row',
  report: tappedFrom('recordings_map'),
}

/** A play that closed after sounding, as it is reported. */
export interface ReportedPlay {
  recordingId: string
  origin: PlayOrigin
  listenedMs: number
  /** The heard length, 0 when it was never known. */
  lengthMs: number
  endedBy: EndedBy
  /** Whether a lock-screen or headset control acted on the play. */
  systemControlled: boolean
}

/**
 * How a play ended: `skip` by the queue's next, previous, or jump, `ended` at its end, `stop`
 * for any other end, and `start` for a link the app cannot time, which is decided as it starts.
 */
export type PlayEnd = 'skip' | 'ended' | 'stop' | 'start'

/** One play as it ends, with what the play history row is decided from. */
export interface EndedPlay {
  kind: 'recording' | 'link'
  /** False for a link the app cannot time: one in an embed or opened in its own app or site. */
  timed: boolean
  listenedMs: number
  /** The heard length, or null when it is not known. */
  lengthMs: number | null
  end: PlayEnd
  /** Whether the play restarts the item that played just before it. */
  restartsPrevious: boolean
  openedExternally: boolean
  /** The link's service; null for a recording. */
  service: Provider | null
}

/** The play history fields of a play event row. */
export interface PlayRowFields {
  listened_ms: number
  timed: boolean
  skipped: boolean
  repeated: boolean
  opened_externally: boolean
  service: Provider | null
}

/**
 * The play history fields to write for `play`, or null when it writes no row. A timed play
 * that is skipped is always written; any other timed play needs the threshold. A play the app
 * cannot time is written once, as it starts, and any later end of it writes nothing.
 */
export function decidePlayRow(play: EndedPlay): PlayRowFields | null {
  const shared = {
    timed: play.timed,
    repeated: play.restartsPrevious,
    opened_externally: play.openedExternally,
    service: play.service,
  }
  if (!play.timed) {
    return play.end === 'start' ? { ...shared, listened_ms: 0, skipped: false } : null
  }
  if (play.end === 'start') return null
  const skipped = play.end === 'skip'
  if (!skipped && !meetsPlayThreshold(play.listenedMs, play.lengthMs)) return null
  return { ...shared, listened_ms: play.listenedMs, skipped }
}

/** The row of a link play, written once as the link starts in the player or opens in its own
 * app or site, since the app cannot time it. */
export function linkPlayRow(service: Provider, openedExternally: boolean): PlayRowFields {
  return {
    listened_ms: 0,
    timed: false,
    skipped: false,
    repeated: false,
    opened_externally: openedExternally,
    service,
  }
}

/** One recording's play, timed on the injected clock. */
export interface PlayRecord {
  recordingId: string
  context: PlayContext
  listId: string | null
  /** The tune whose page queue asked for the play, for the `tune` context. */
  tuneId: string | null
  startedAt: number
  listenedMs: number
  skipped: boolean
  repeated: boolean
}

/**
 * How long `lengthMs` of audio takes to hear at `speedPercent`, so "the whole item" means the
 * whole item at any speed.
 */
export function heardLengthMs(lengthMs: number, speedPercent: number): number {
  return speedPercent > 0 ? Math.round((lengthMs * 100) / speedPercent) : lengthMs
}

/** Whether `listenedMs` of an item `lengthMs` long is a play; an unknown length needs the
 * full threshold. */
function meetsPlayThreshold(listenedMs: number, lengthMs: number | null): boolean {
  const needed =
    lengthMs !== null && lengthMs > 0 ? Math.min(PLAY_THRESHOLD_MS, lengthMs) : PLAY_THRESHOLD_MS
  return listenedMs > 0 && listenedMs >= needed
}

interface OpenPlay {
  recordingId: string
  origin: PlayOrigin
  lengthMs: number
  span: AudibleSpan
  listenedMs: number
  systemControlled: boolean
  restartsPrevious: boolean
}

/**
 * Times one recording at a time by wall-clock time while it plays, at any speed, and writes it
 * as a play when it ends having met the threshold, or skipped by the queue after it started.
 * Every play that sounded at all, written or not, also goes to `onEnded`.
 */
export class PlayLog {
  #open: OpenPlay | null = null

  constructor(
    private readonly now: () => number,
    private readonly write: (record: PlayRecord) => void,
    private readonly onEnded: (ended: ReportedPlay) => void = () => {},
  ) {}

  /** The recording the open play is for. */
  get current(): string | null {
    return this.#open?.recordingId ?? null
  }

  /** Where the open play was asked for. */
  get origin(): PlayOrigin | null {
    return this.#open?.origin ?? null
  }

  /**
   * Ends any open play, as a skip when `transition` says the queue moved on from it, then opens
   * one for `recordingId`, not yet playing.
   */
  start(
    recordingId: string,
    origin: PlayOrigin,
    lengthMs = 0,
    transition: PlayTransition = NO_TRANSITION,
  ): void {
    this.end('skipped', transition.skipsPlayUnderWay)
    this.#open = {
      recordingId,
      origin,
      lengthMs,
      span: new AudibleSpan(),
      listenedMs: 0,
      systemControlled: false,
      restartsPrevious: transition.restartsPrevious ?? false,
    }
  }

  /** Notes that a control outside the app acted on the open play. */
  systemControlled(): void {
    if (this.#open) this.#open.systemControlled = true
  }

  /** The trimmed length as heard at the current speed, once the engine knows it. */
  setLength(lengthMs: number): void {
    if (this.#open) this.#open.lengthMs = lengthMs
  }

  playing(isPlaying: boolean): void {
    const open = this.#open
    if (!open) return
    if (isPlaying) open.span.start(this.now())
    else open.listenedMs += open.span.stop(this.now())
  }

  /**
   * Reports the open play if it sounded, writes it if it met the threshold or `skipped` says the
   * queue moved on from it, and closes it.
   */
  end(endedBy: EndedBy, skipped = false): void {
    const open = this.#open
    if (!open) return
    this.playing(false)
    this.#open = null
    if (open.listenedMs > 0) {
      this.onEnded({
        recordingId: open.recordingId,
        origin: open.origin,
        listenedMs: open.listenedMs,
        lengthMs: open.lengthMs,
        endedBy,
        systemControlled: open.systemControlled,
      })
    }
    // A play that never started has no start time to write, even when it is skipped.
    const startedAt = open.span.startedAt
    if (startedAt === null) return
    const row = decidePlayRow({
      kind: 'recording',
      timed: true,
      listenedMs: open.listenedMs,
      lengthMs: open.lengthMs > 0 ? open.lengthMs : null,
      end: skipped ? 'skip' : endedBy === 'finished' ? 'ended' : 'stop',
      restartsPrevious: open.restartsPrevious,
      openedExternally: false,
      service: null,
    })
    if (!row) return
    this.write({
      recordingId: open.recordingId,
      context: open.origin.context,
      listId: open.origin.listId ?? null,
      tuneId: open.origin.tuneId ?? null,
      startedAt,
      listenedMs: row.listened_ms,
      skipped: row.skipped,
      repeated: row.repeated,
    })
  }

  /**
   * Ends the open play as `endedBy` and opens a fresh one for the same item, not yet playing,
   * from `origin` or else where the ended play was asked for.
   */
  flush(endedBy: EndedBy, origin?: PlayOrigin): void {
    const open = this.#open
    if (!open) return
    this.end(endedBy)
    this.start(open.recordingId, origin ?? open.origin, open.lengthMs)
  }

  /**
   * Plays the open play's item again from `origin`, as `transition` follows the play under way:
   * a fresh play of the same item, not yet playing.
   */
  replay(origin: PlayOrigin, transition: PlayTransition): void {
    const open = this.#open
    if (open) this.start(open.recordingId, origin, open.lengthMs, transition)
  }

  /** Closes the open play without writing it. */
  drop(): void {
    this.#open = null
  }
}
