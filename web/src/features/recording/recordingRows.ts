import { knownRecordedDate } from '../../text/format'
import type { AttributeCardRow } from '../../ui/attributes/AttributesCard'
import { preloadDateControls } from '../../ui/form/LazyDateControls'
import { PLAYERS_LABEL } from '../recordings/recordingsCopy'
import type { RecordingView } from '../recordings/useRecordings'
import { RECORDED_HEADER } from '../stats/copy'
import { LINKED_TUNE_LABEL } from './recordingPageCopy'

export type RecordingAttributeId = 'tune' | 'recorded' | 'players'

export interface RecordingAttributeRow extends AttributeCardRow {
  id: RecordingAttributeId
}

/**
 * A recording's detail rows, in the order every layout shows them: the tune it is filed under,
 * which runs `openTune` on press, only while it has one, then the rows shown set or not.
 */
export function recordingRows(
  view: RecordingView,
  { openTune }: { openTune: () => void },
): RecordingAttributeRow[] {
  const { recording } = view
  const rows: RecordingAttributeRow[] = [
    {
      id: 'recorded',
      label: RECORDED_HEADER,
      text: knownRecordedDate(recording),
      onPressStart: preloadDateControls,
    },
    { id: 'players', label: PLAYERS_LABEL, text: recording.players || null },
  ]
  return view.tuneId
    ? [
        {
          id: 'tune',
          label: LINKED_TUNE_LABEL,
          text: view.tuneTitle,
          onPress: openTune,
          chevron: true,
        },
        ...rows,
      ]
    : rows
}
