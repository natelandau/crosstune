import { useCallback } from 'react'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { countBucket } from '../../usage/buckets'
import type { AudioFormat } from '../../usage/events'
import { useDb } from '../../db/DbProvider'
import type { CrosstuneDb } from '../../db/schema'
import { readPlayingRecordings } from '../../billing/playingRecordings'
import { usePlanOrUnknown } from '../../billing/usePlan'
import { useLatest } from '../../ui/useLatest'
import { notAdded } from '../plan/planCopy'
import { useLastPlaceReport } from '../plan/useLastPlaceReport'
import { addAudioFiles, audioFormatOf } from './addAudioFiles'

/** Imports that run one after the other, and what they could not add. */
interface ImportRun {
  /** Settles with the newest import. */
  last: Promise<void>
  /** Each refusal once, in the order met. */
  refusals: Set<string>
  /** How many files the plan had no room for. */
  notAdded: number
}

/** Each database's imports still running. Kept outside the hook, since an import outlives the
 * screen that started it. */
const importRuns = new WeakMap<CrosstuneDb, ImportRun>()

/** How many more recordings fit `limit`, or null for no limit or a failed read. */
async function readRoom(db: CrosstuneDb, limit: number | null): Promise<number | null> {
  if (limit === null) return null
  return (await readPlayingRecordings(db, limit))?.room ?? null
}

/** The refusals of a run and how many files did not fit `limit`, or null when all were added. */
function problemLine(run: ImportRun, limit: number | null): string | null {
  const overLimit = limit !== null && run.notAdded > 0 ? [notAdded(run.notAdded, limit)] : []
  return [...run.refusals, ...overLimit].join(' ') || null
}

/**
 * Adds audio files already on the device as recordings, filed under `tuneId` or unfiled, as many
 * as the plan has room for. Imports run one after the other, whichever screen started them, so each
 * has only the room the one before it left. A pick replaces the caller's error with the run's
 * problems so far, null for none. Each import then reports every problem of the run, since its own
 * screen may have opened after an earlier one. The promise never rejects.
 */
export function useAudioImport(
  tuneId: string | null,
  onError: (message: string | null) => void,
): (files: File[]) => Promise<void> {
  const db = useDb()
  const analytics = useAnalytics()
  const limitRef = useLatest(usePlanOrUnknown().recordingLimit)
  const reportLastPlace = useLastPlaceReport()
  const onErrorRef = useLatest(onError)
  const reportProblems = useCallback(
    (run: ImportRun, limit: number | null) => {
      const line = problemLine(run, limit)
      if (line !== null) onErrorRef.current(line)
    },
    [onErrorRef],
  )
  const importBatch = useCallback(
    async (files: File[], run: ImportRun) => {
      const limit = limitRef.current
      const result = await addAudioFiles(db, files, tuneId, () => readRoom(db, limit))
      if (result.refusal !== null) run.refusals.add(result.refusal)
      run.notAdded += result.notAdded
      reportProblems(run, limit)
      if (result.added.length > 0) {
        void reportLastPlace(result.added.map(({ recordingId }) => recordingId))
      }
      const countByFormat = new Map<AudioFormat, number>()
      for (const { file } of result.added) {
        const format = audioFormatOf(file)
        countByFormat.set(format, (countByFormat.get(format) ?? 0) + 1)
      }
      // One report per format, for the files that landed, even when others in the batch were refused.
      for (const [format, count] of countByFormat) {
        analytics.send('audio_imported', {
          count_bucket: countBucket(count),
          format,
          via: 'picker',
        })
      }
    },
    [analytics, db, tuneId, reportProblems, limitRef, reportLastPlace],
  )
  return useCallback(
    (files: File[]) => {
      let run = importRuns.get(db)
      if (!run) {
        run = { last: Promise.resolve(), refusals: new Set(), notAdded: 0 }
        importRuns.set(db, run)
      }
      const joined = run
      onErrorRef.current(problemLine(joined, limitRef.current))
      const mine = joined.last
        .then(() => importBatch(files, joined))
        .finally(() => {
          if (joined.last === mine) importRuns.delete(db)
        })
      joined.last = mine
      return mine
    },
    [db, importBatch, limitRef, onErrorRef],
  )
}
