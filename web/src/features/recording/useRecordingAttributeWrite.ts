import { useCallback, useState } from 'react'
import type { RecordingRow } from '../../api/types'
import type { Instrument } from '../../api/vocabulary'
import { RECORDING_NOT_FOUND, RowGoneError } from '../../commands/messages'
import { same } from '../../commands/bulk'
import {
  updateRecording,
  updateRecordingTuning,
  type RecordedDatePatch,
} from '../../commands/recordings'
import { useDb } from '../../db/DbProvider'
import type { LocalRecording } from '../../db/types'
import type { TuningPatch } from '../../domain/instruments'
import { messageFor } from '../../ui/useAction'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import type { AnalyticsClient } from '../../usage/client'
import { RECORDING_FIELDS, type RecordingField } from '../../usage/events'
import { recordingOrigin } from '../../usage/origin'
import { reportRecordingFiled, reportRecordingUnfiled } from '../recordings/reportRecordingFiled'

/** The fields a recording's row editors write. */
export type RecordingPatch = RecordedDatePatch &
  Partial<
    Pick<
      RecordingRow,
      | 'label'
      | 'tune_id'
      | 'player_names'
      | 'source_name'
      | 'source_url'
      | 'key'
      | 'mode'
      | 'tunings'
      | 'notes'
    >
  >

export interface RecordingAttributeWrite {
  /** Writes the patch to the recording the hook was opened for. */
  write: (patch: RecordingPatch) => Promise<void>
  /** Changes one instrument's tuning or capo on that recording. */
  writeTuning: (instrument: Instrument, patch: TuningPatch) => Promise<void>
  /** Runs a write of the recording's own, such as its place, reporting a refusal as `write` does. */
  run: (save: () => Promise<unknown>) => Promise<void>
  /** The last write's refusal. */
  error: string | null
  /** Puts another failure on the write's error line, or clears it. */
  setError: (message: string | null) => void
}

/**
 * The patch's fields each analytics field reads, compared with the row the patch replaces. The
 * mode is part of the key, as its row shows them together.
 */
const DETAIL_FIELDS = {
  players: ['player_names'],
  source: ['source_name'],
  source_link: ['source_url'],
  key: ['key', 'mode'],
  tunings: ['tunings'],
} as const satisfies Record<
  RecordingField,
  readonly (keyof RecordingPatch & keyof LocalRecording)[]
>

/** The details a patch changes, by the names analytics reports them under. */
function changedDetails(before: LocalRecording, patch: RecordingPatch): RecordingField[] {
  return RECORDING_FIELDS.filter((field) =>
    DETAIL_FIELDS[field].some((column) => {
      const next = patch[column]
      return next !== undefined && !same(next, before[column] ?? null)
    }),
  )
}

/** Reports what a written patch changed: a rename, a filing or unfiling, or its details. */
function reportPatch(analytics: AnalyticsClient, before: LocalRecording, patch: RecordingPatch) {
  const props = { origin: recordingOrigin(before), recording_id: before.id }
  if (patch.label !== undefined && patch.label !== (before.label ?? null)) {
    analytics.send('recording_renamed', props)
  }
  const details = changedDetails(before, patch)
  if (details.length > 0) {
    analytics.send('recording_details_edited', { fields_changed: details, ...props })
  }
  if (patch.tune_id === undefined) return
  if (patch.tune_id) reportRecordingFiled(analytics, before, patch.tune_id)
  else if (before.tune_id) reportRecordingUnfiled(analytics, before)
}

/** Writes one recording's fields from its row editors, under the same rules as every edit. */
export function useRecordingAttributeWrite(recordingId: string): RecordingAttributeWrite {
  const db = useDb()
  const analytics = useAnalytics()
  const [error, setError] = useState<string | null>(null)

  const run = useCallback(async (save: () => Promise<unknown>) => {
    setError(null)
    try {
      await save()
    } catch (caught) {
      setError(messageFor(caught))
    }
  }, [])

  const write = useCallback(
    (patch: RecordingPatch) =>
      run(async () => {
        // Read first, since the reports classify by the row the write replaces.
        const before = await db.recordings.get(recordingId)
        if (!before || before.deleted_at) throw new RowGoneError(RECORDING_NOT_FOUND)
        await updateRecording(db, recordingId, patch)
        reportPatch(analytics, before, patch)
      }),
    [db, analytics, recordingId, run],
  )

  const writeTuning = useCallback(
    (instrument: Instrument, patch: TuningPatch) =>
      run(async () => {
        const before = await updateRecordingTuning(db, recordingId, instrument, patch)
        if (!before) return
        analytics.send('recording_details_edited', {
          fields_changed: ['tunings'],
          origin: recordingOrigin(before),
          recording_id: recordingId,
        })
      }),
    [db, analytics, recordingId, run],
  )

  return { write, writeTuning, run, error, setError }
}
