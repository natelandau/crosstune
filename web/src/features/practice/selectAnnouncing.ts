import type { LocalRecordingLoop } from '../../db/types'
import { LOOP_SELECTED } from './practiceCopy'
import type { LoopPlayback } from './useLoopPlayback'

/** What selecting a loop by its id needs: the rows to find it in, and how to name and say it. */
export interface LoopSelection {
  rows: readonly LocalRecordingLoop[]
  playback: Pick<LoopPlayback, 'select'>
  nameOf: (row: LocalRecordingLoop) => string
  announce: (text: string) => void
}

/**
 * Selects loop `id`, or no loop for null, and says the selected loop's name to assistive
 * technology, so every control that picks a loop announces it the same way. Returns the row it
 * selected.
 */
export function selectAnnouncing(
  { rows, playback, nameOf, announce }: LoopSelection,
  id: string | null,
): LocalRecordingLoop | undefined {
  playback.select(id)
  const row = id === null ? undefined : rows.find((loop) => loop.id === id)
  if (row) announce(LOOP_SELECTED(nameOf(row)))
  return row
}
