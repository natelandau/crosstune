import * as Sentry from '@sentry/react'
import {
  createContext,
  useContext,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
} from 'react'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import {
  createPlaybackReporter,
  playedRows,
  type PlaybackReporter,
} from '../../usage/playbackReporter'
import { recordEvent } from '../../commands/events'
import { newId } from '../../commands/write'
import { DbContext } from '../../db/DbProvider'
import type { CrosstuneDb } from '../../db/schema'
import { useLatest } from '../../ui/useLatest'
import type { EndedBy } from '../../usage/events'
import { isProvider } from '../links/detect'
import { iso, onPageLeave, type PageLeave } from './activity'
import {
  heardLengthMs,
  linkPlayRow,
  PlayLog,
  RECORDING_SCREEN_ORIGIN,
  tappedFrom,
  NO_TRANSITION,
  type PlayOrigin,
  type PlayRecord,
  type PlayTransition,
} from './playLog'
import type { PlaybackEngine, PlaybackState } from './playbackEngine'
import type { PlayerItem } from '../../domain/playerItem'

/**
 * How practice takes the loaded recording's time from the play log and gives it back.
 * While practice is open, its practice log decides what the time spent there becomes.
 */
export interface PlayLogControl {
  /**
   * Practice now shows `recordingId`: ends the play under way and opens one in the
   * `recording_screen` context. Returns whether the recording was already the one loaded, so its
   * playing state is the engine's current one.
   */
  practiceOpened: (recordingId: string) => boolean
  /**
   * Whether practice's play is counting time: practice passes its audio playing outside the
   * trim view. The engine's own playing state is not followed while practice holds the play.
   */
  practicePlaying: (counting: boolean) => void
  /**
   * Whether practice's recording is the one loaded. Until it is, the engine plays another
   * recording, whose audio and settings are not the visit's.
   */
  practiceLoaded: () => boolean
  /**
   * Practice has let go: keeps its play when `keep`, or drops it when the visit became a
   * practice session. Playing on in the dock afterward is a fresh play. `leaving` says the page
   * went away, after which practice still open starts its next visit at once.
   */
  practiceClosed: (keep: boolean, leaving?: PageLeave) => void
  /** Link `linkId` opened in its own app or site, from `origin`. */
  linkOpenedExternally: (linkId: string, origin: PlayOrigin) => void
}

/** A link play to write, once, as it starts or opens. */
interface LinkPlay {
  linkId: string
  origin: PlayOrigin
  openedExternally: boolean
}

/** The play log as the player drives it: what practice reaches, and a replay of the loaded
 * item, which the player asks for when a play restarts the recording it holds. */
export interface PlayerPlayLog extends PlayLogControl {
  /** The loaded recording plays again from `origin`, as `transition` follows the play under way. */
  replay: (origin: PlayOrigin, transition: PlayTransition) => void
}

/** A play on practice, which keeps reporting from there while it plays on in the dock. */
const PRACTICE_ORIGIN = RECORDING_SCREEN_ORIGIN
const PLAYED_ON_ORIGIN: PlayOrigin = { context: 'dock', report: RECORDING_SCREEN_ORIGIN.report }

/**
 * Where the play reopened after a playlist's natural end comes from: a Play pressed in the dock,
 * unless the list replays the recording, which replaces it. Any other play keeps its origin.
 */
function afterNaturalEnd(origin: PlayOrigin): PlayOrigin | undefined {
  if (origin.report?.queue !== 'playlist') return undefined
  return { ...origin, report: tappedFrom('player') }
}

/** Why a play open as the page goes away ends: hidden is a pause, unloaded is a close. */
function leftAs(how: PageLeave): EndedBy {
  return how === 'hidden' ? 'paused' : 'closed'
}

const detached: PlayLogControl = {
  practiceOpened: () => false,
  practicePlaying: () => {},
  practiceLoaded: () => true,
  practiceClosed: () => {},
  linkOpenedExternally: () => {},
}

// Practice rendered without PlayerProvider, as in a test with a fake player,
// logs nothing.
export const PlayLogContext = createContext<PlayLogControl>(detached)

export function usePlayLogControl(): PlayLogControl {
  return useContext(PlayLogContext)
}

async function recordPlay(db: CrosstuneDb, record: PlayRecord, createdAt: number): Promise<void> {
  const recording = await db.recordings.get(record.recordingId)
  await recordEvent(db, 'play_events', {
    id: newId(),
    tune_id: recording?.tune_id ?? record.tuneId,
    recording_id: record.recordingId,
    link_id: null,
    context: record.context,
    list_id: record.listId,
    started_at: iso(record.startedAt),
    listened_ms: record.listenedMs,
    timed: true,
    service: null,
    opened_externally: false,
    skipped: record.skipped,
    repeated: record.repeated,
    created_at: iso(createdAt),
  })
}

async function recordLinkPlay(db: CrosstuneDb, play: LinkPlay, at: number): Promise<void> {
  const link = await db.recording_links.get(play.linkId)
  const service = link && isProvider(link.provider) ? link.provider : 'other'
  await recordEvent(db, 'play_events', {
    id: newId(),
    tune_id: link?.tune_id ?? play.origin.tuneId ?? null,
    recording_id: null,
    link_id: play.linkId,
    context: play.origin.context,
    list_id: play.origin.listId ?? null,
    started_at: iso(at),
    ...linkPlayRow(service, play.openedExternally),
    created_at: iso(at),
  })
}

/**
 * Logs each recording the player plays, timed while the engine reports it playing. An embed
 * gives no play, pause, or end signal, so a link is written once, untimed, as it loads or plays
 * again after Stop, and reported when it leaves the player or stops. Reaching the end closes the
 * play, so playing it again is another. `transition` says how the loaded item's play follows
 * the one before it. A play open when the page goes away is written then, since the page may
 * never come back; a tab merely hidden while it plays keeps its play going.
 */
export function usePlayLog(
  engine: PlaybackEngine,
  item: PlayerItem | null,
  origin: PlayOrigin,
  {
    transition = NO_TRANSITION,
    now = Date.now,
    linkStopped = false,
  }: {
    transition?: PlayTransition
    now?: () => number
    /** The loaded link's embed is unloaded: its play ends as a pause, and playing it again is
     * a new play. */
    linkStopped?: boolean
  } = {},
): PlayerPlayLog {
  const db = useContext(DbContext)
  const analytics = useAnalytics()
  const itemRef = useLatest(item)
  const originRef = useLatest(origin)
  const transitionRef = useLatest(transition)
  const linkStoppedRef = useLatest(linkStopped)
  // Set by the effect below, which builds a log per database: a play belongs to the database
  // that was open while it played, never the one a new user brings in.
  const logRef = useRef<PlayLog | null>(null)
  // The recording practice has taken over, whose play practice ends.
  const practiceOwned = useRef<string | null>(null)
  // Whether the engine's length belongs to the open play. A new item's play waits for the
  // outgoing recording to unload (length 0), so its last ticks never set the new length.
  const lengthReady = useRef(true)
  // Built beside the log, for the same database.
  const reporterRef = useRef<PlaybackReporter | null>(null)
  const writeLinkPlayRef = useRef<((play: LinkPlay) => void) | null>(null)
  // The link in the player and where it was asked for, reported when it leaves.
  const openLink = useRef<{ linkId: string; origin: PlayOrigin } | null>(null)
  // The recording practice handed back. Its next play opens a render later, so a page that
  // unloads its recording as practice closes leaves no play for the instant between.
  const handedBack = useRef<string | null>(null)
  const [handBacks, setHandBacks] = useState(0)

  // A layout effect, so the log exists before practice's effects, which run first
  // as its descendants, reach it.
  useLayoutEffect(() => {
    const reporter = createPlaybackReporter(analytics, db ? playedRows(db) : null)
    const log = new PlayLog(
      now,
      (record) => {
        // A lost play is not worth interrupting the musician over, only reporting.
        if (!db) return
        void recordPlay(db, record, now()).catch((error: unknown) =>
          Sentry.captureException(
            new Error(`Failed to record a play of recording ${record.recordingId}`, {
              cause: error,
            }),
          ),
        )
      },
      (ended) => void reporter.ended(ended),
    )
    logRef.current = log
    reporterRef.current = reporter
    writeLinkPlayRef.current = (play) => {
      if (!db) return
      void recordLinkPlay(db, play, now()).catch((error: unknown) =>
        Sentry.captureException(
          new Error(`Failed to record a play of link ${play.linkId}`, { cause: error }),
        ),
      )
    }
    lengthReady.current = true
    const loaded = itemRef.current
    if (loaded?.kind === 'recording') log.start(loaded.id, originRef.current)
    openLink.current =
      loaded?.kind === 'link' && !linkStoppedRef.current
        ? { linkId: loaded.id, origin: originRef.current }
        : null
    const unsubscribeSystem = engine.onSystemAction(() => log.systemControlled())

    // Following the engine, not the player, so a pause from the lock screen or a headset
    // counts. Only a change of `playing` is passed on: the outgoing recording keeps reporting
    // until it is unloaded, and its playing must not run into the next item's play.
    let prev: PlaybackState = engine.getState()
    const unsubscribe = engine.subscribe((state) => {
      if (state.lengthMs === 0) lengthReady.current = true
      else if (lengthReady.current) log.setLength(heardLengthMs(state.lengthMs, state.speedPercent))
      if (state.playing !== prev.playing && practiceOwned.current === null)
        log.playing(state.playing)
      prev = state
    })

    const unsubscribeLeave = onPageLeave((how) => {
      const link = openLink.current
      if (how === 'pagehide' && link) {
        openLink.current = null
        void reporter.linkEnded({ ...link, endedBy: 'closed' })
      }
      if (practiceOwned.current !== null || log.current === null) return
      // A desktop tab keeps playing behind another, and that is still one listen.
      if (how === 'hidden' && engine.getState().playing) return
      log.flush(leftAs(how))
      log.playing(engine.getState().playing)
    })
    return () => {
      unsubscribeLeave()
      unsubscribeSystem()
      unsubscribe()
      log.drop()
      logRef.current = null
      reporterRef.current = null
      writeLinkPlayRef.current = null
      openLink.current = null
    }
  }, [db, engine, now, itemRef, originRef, linkStoppedRef, analytics])

  // Subscribed apart from the log, and only again for a new engine, so it stays ahead of the
  // queue's end listener: a replay the queue starts at an end must find the ended play closed.
  // A visit to practice is one unit whatever it plays; practice ends its play.
  useLayoutEffect(
    () =>
      engine.onEnded(() => {
        const log = logRef.current
        const origin = log?.origin
        if (!log || practiceOwned.current !== null || !origin) return
        log.flush('finished', afterNaturalEnd(origin))
      }),
    [engine],
  )

  const recordingId = item?.kind === 'recording' ? item.id : null
  const linkId = item?.kind === 'link' ? item.id : null
  useEffect(() => {
    const log = logRef.current
    if (!log) return
    const endedBy = itemRef.current === null ? 'closed' : 'skipped'
    const link = openLink.current
    if (link && (link.linkId !== linkId || linkStopped)) {
      openLink.current = null
      void reporterRef.current?.linkEnded({
        ...link,
        endedBy: link.linkId === linkId ? 'paused' : endedBy,
      })
    }
    if (linkId !== null && !linkStopped && openLink.current === null) {
      openLink.current = { linkId, origin: originRef.current }
      writeLinkPlayRef.current?.({ linkId, origin: originRef.current, openedExternally: false })
    }
    if (recordingId === log.current) return
    const { skipsPlayUnderWay } = transitionRef.current
    if (recordingId === null) {
      log.end(endedBy, skipsPlayUnderWay)
      return
    }
    lengthReady.current = engine.getState().lengthMs === 0
    log.start(recordingId, originRef.current, 0, transitionRef.current)
  }, [recordingId, linkId, linkStopped, engine, itemRef, originRef, transitionRef])

  // After the item effect, so a recording unloaded in this render has already left the log.
  useEffect(() => {
    const id = handedBack.current
    handedBack.current = null
    const log = logRef.current
    const current = itemRef.current
    if (id === null || !log || log.current !== null || practiceOwned.current !== null) return
    if (current?.kind !== 'recording' || current.id !== id) return
    const state = engine.getState()
    log.start(id, PLAYED_ON_ORIGIN, heardLengthMs(state.lengthMs, state.speedPercent))
    log.playing(state.playing)
  }, [handBacks, engine, itemRef])

  return useMemo<PlayerPlayLog>(
    () => ({
      practiceOpened: (id) => {
        practiceOwned.current = id
        const log = logRef.current
        if (!log) return false
        const loaded = log.current === id || handedBack.current === id
        handedBack.current = null
        // Opening practice closes the play under way; the visit is a play of its own.
        log.end('closed')
        if (loaded) {
          const state = engine.getState()
          log.start(id, PRACTICE_ORIGIN, heardLengthMs(state.lengthMs, state.speedPercent))
        } else {
          lengthReady.current = engine.getState().lengthMs === 0
          log.start(id, PRACTICE_ORIGIN)
        }
        return loaded
      },
      practicePlaying: (counting) => {
        if (practiceOwned.current !== null) logRef.current?.playing(counting)
      },
      practiceLoaded: () => {
        const current = itemRef.current
        return current?.kind === 'recording' && current.id === practiceOwned.current
      },
      practiceClosed: (keep, leaving) => {
        const id = practiceOwned.current
        practiceOwned.current = null
        const log = logRef.current
        if (!log) return
        if (keep) log.end(leaving ? leftAs(leaving) : 'closed')
        else log.drop()
        const current = itemRef.current
        if (id === null || current?.kind !== 'recording' || current.id !== id) return
        handedBack.current = id
        setHandBacks((n) => n + 1)
      },
      replay: (origin, transition) => {
        const log = logRef.current
        if (!log || practiceOwned.current !== null) return
        log.replay(origin, transition)
        log.playing(engine.getState().playing)
      },
      linkOpenedExternally: (linkId, origin) =>
        writeLinkPlayRef.current?.({ linkId, origin, openedExternally: true }),
    }),
    [engine, itemRef],
  )
}
