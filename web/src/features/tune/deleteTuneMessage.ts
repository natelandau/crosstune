import { isNotUploaded, type LocalFileState } from '../../db/recordings'
import { countTunes, countTunesTitleCase } from '../../text/format'
import { countRecordings, countRecordingsTitleCase } from '../recordings/recordingsCopy'
import { DELETE } from '../../ui/confirmCopy'
import type { ConfirmOption } from '../../ui/confirmQuestion'

/** The confirmation's title for one tune, which names it as stored. */
export function deleteTuneTitle(title: string): string {
  return `Delete "${title}"?`
}

/** The bulk confirmation's title, which counts the tunes. */
export function deleteTunesTitle(tuneCount: number): string {
  return `Delete ${countTunes(tuneCount)}?`
}

/** The action that deletes the tunes and keeps their recordings: Delete Tune. */
export function deleteTunesAction(tuneCount: number): string {
  return tuneCount === 1 ? 'Delete Tune' : `Delete ${countTunesTitleCase(tuneCount)}`
}

/** The recordings a tune delete names: a lone one without its count, as "its recording". */
function namedRecordings(count: number): string {
  return count === 1 ? 'recording' : countRecordings(count)
}

/** The recordings as a control label names them, in title case: "Recording" or "3 Recordings". */
function namedRecordingsTitleCase(count: number): string {
  return count === 1 ? 'Recording' : countRecordingsTitleCase(count)
}

/** The action that deletes the tunes and their recordings: Delete Tune and 3 Recordings. */
export function deleteTunesWithRecordingsAction(tuneCount: number, recordingCount: number): string {
  return `${deleteTunesAction(tuneCount)} and ${namedRecordingsTitleCase(recordingCount)}`
}

/** Only each recording's file state is read, so any recording view satisfies this. */
interface Recorded {
  file: { local_state: LocalFileState } | null | undefined
}

/** What a tune delete's confirmation says besides its title. */
export interface DeleteTunesCopy {
  message: string
  action: string
  /** Present only when the delete can remove a recording. */
  option?: ConfirmOption
}

/**
 * The message, action, and option of a confirmation that deletes `tuneCount` tunes.
 * `recordings` are the ones the delete can remove if the musician opts in; without any, the
 * confirmation offers no option.
 */
export function deleteTunesCopy(
  tuneCount: number,
  recordings: readonly Recorded[],
): DeleteTunesCopy {
  const [possessive, leadingPossessive] = tuneCount === 1 ? ['its', 'Its'] : ['their', 'Their']
  const removes = `This removes ${possessive} links and list entries.`
  const count = recordings.length
  if (count === 0) return { message: removes, action: DELETE }
  const named = namedRecordings(count)
  const kept = `${named} ${count === 1 ? 'is' : 'are'}`
  const selectedMessage = `This removes ${possessive} links, list entries, and ${countRecordings(count)}.`
  return {
    message: `${removes} ${leadingPossessive} ${kept} kept under Unfiled in Recordings.`,
    action: deleteTunesAction(tuneCount),
    option: {
      label: `Also Delete ${leadingPossessive} ${namedRecordingsTitleCase(count)}`,
      selectedAction: deleteTunesWithRecordingsAction(tuneCount, count),
      selectedMessage: recordings.some((view) => isNotUploaded(view.file))
        ? `${selectedMessage} Some of these recordings have not uploaded, so they cannot be recovered.`
        : selectedMessage,
    },
  }
}
