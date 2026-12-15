import { containsText } from '../../text/fold'
import type { RecordingView } from './useRecordings'

/** A recording's own label, trimmed; empty when it has none. */
export function recordingLabel(view: RecordingView): string {
  return view.recording.label?.trim() ?? ''
}

/** The text a search finds a recording by: its own label, its tune's title, and its location. */
export function recordingSearchFields(view: RecordingView): string[] {
  return [recordingLabel(view), view.tuneTitle ?? '', view.shownPlace ?? '']
}

/** Whether a search finds a recording by any of its `recordingSearchFields`. */
export function recordingMatches(view: RecordingView, query: string): boolean {
  const needle = query.trim()
  return recordingSearchFields(view).some((field) => containsText(field, needle))
}
