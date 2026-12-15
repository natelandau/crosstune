import { useLiveQuery } from 'dexie-react-hooks'
import { useEffect, useMemo } from 'react'
import { INSTRUMENTS, type RecordingSource } from '../../api/vocabulary'
import { useAuthSession } from '../../auth/AuthContext'
import { settingsId } from '../../commands/settings'
import type { CrosstuneDb } from '../../db/schema'
import { storedInstruments } from '../../db/types'
import { useSyncEngine } from '../../sync/SyncProvider'
import { localTimeZone } from '../../text/localDate'
import { localDate } from './calendar'
import { computeStats } from './computeStats'
import type { Stats, StatsInput, StatsTune } from './types'

/** The `source` of a recording made in Crosstune. Stats count only these. */
const MADE_IN_CROSSTUNE: RecordingSource = 'microphone'

export interface StatsView {
  stats: Stats
  /** The rows the stats were computed from, for computing one period of the page at a time. */
  input: StatsInput
  /** The local date the stats were computed for, `YYYY-MM-DD`. */
  today: string
  /** Every tune by id, deleted ones included, for the lines that name a tune. */
  tunesById: ReadonlyMap<string, StatsTune>
  /** What a recording line calls a recording: its tune's title, else its label, else null. */
  recordingTitles: ReadonlyMap<string, string | null>
}

/** The local date the stats are for, and the zone every instant is read in. */
export interface StatsDay {
  /** `YYYY-MM-DD`. */
  today: string
  timeZone: string
}

/**
 * The local day of `now` in the device's zone. A caller keeps the result in state, so a page
 * left open past midnight keeps its date until reopened.
 */
export function statsDayOf(now: Date): StatsDay {
  const timeZone = localTimeZone()
  return { today: localDate(now.toISOString(), timeZone), timeZone }
}

/**
 * The stats for the rows on the device, live, or undefined until they have been read.
 * `computeStats` runs again only when a read store changes. With `history`, the event stores
 * are read too and the events pull starts once on mount; the page draws from what is stored
 * and redraws as pages land. Without it, as for a summary, the event stores are left alone.
 */
export function useStats(
  db: CrosstuneDb,
  { today, timeZone }: StatsDay,
  { history = true }: { history?: boolean } = {},
): StatsView | undefined {
  const { userId } = useAuthSession()
  const engine = useSyncEngine()

  const rows = useLiveQuery(async () => {
    const [tunes, userTunes, recordings, links, lists, scans, places, settings] = await Promise.all(
      [
        db.tunes.toArray(),
        db.user_tunes.toArray(),
        db.recordings.toArray(),
        db.recording_links.toArray(),
        db.lists.toArray(),
        db.scans.toArray(),
        db.places.toArray(),
        db.user_settings.get(settingsId(userId)),
      ],
    )
    const [plays, sessions, views, changes, loops] = history
      ? await Promise.all([
          db.play_events.toArray(),
          db.practice_sessions.toArray(),
          db.scan_views.toArray(),
          db.status_changes.toArray(),
          db.recording_loops.toArray(),
        ])
      : [[], [], [], [], []]
    return {
      tunes,
      userTunes,
      recordings,
      links,
      lists,
      scans,
      places,
      settings,
      plays,
      sessions,
      views,
      changes,
      loops,
    }
  }, [db, userId, history])

  useEffect(() => {
    if (!history) return
    // A failed pull leaves the history already stored on screen; the next visit tries again.
    engine.pullEvents().catch((caught: unknown) => {
      console.warn('stats: could not pull history', caught)
    })
  }, [engine, history])

  return useMemo(() => {
    if (!rows) return undefined
    const played = new Set(storedInstruments(rows.settings) ?? [])
    const input: StatsInput = {
      today,
      time_zone: timeZone,
      instruments: INSTRUMENTS.filter((instrument) => played.has(instrument)),
      tunes: rows.tunes,
      user_tunes: rows.userTunes,
      // An uploaded file or an imported track is not the user's playing, so it counts in no
      // stat. A recording's stats date is when it was added, the one date every recording has.
      recordings: rows.recordings
        .filter((recording) => recording.source === MADE_IN_CROSSTUNE)
        .map((recording) => ({ ...recording, recorded_at: recording.added_at })),
      recording_links: rows.links,
      lists: rows.lists,
      scans: rows.scans,
      scan_views: rows.views,
      play_events: rows.plays,
      practice_sessions: rows.sessions,
      status_changes: rows.changes,
      places: rows.places,
      recording_loops: rows.loops,
    }
    const stats = computeStats(input)
    const tunesById = new Map(rows.tunes.map((tune) => [tune.id, tune]))
    const recordingTitles = new Map(
      rows.recordings.map((recording) => [
        recording.id,
        (recording.tune_id ? tunesById.get(recording.tune_id)?.title : undefined) ??
          recording.label ??
          null,
      ]),
    )
    return { stats, input, today, tunesById, recordingTitles }
  }, [rows, today, timeZone])
}
