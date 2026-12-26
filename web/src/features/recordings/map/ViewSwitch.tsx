import type { RecordingsView } from '../../../layout/recordingsView'
import { useFrame } from '../../../platform/frame'
import { SegmentedChoice } from '../../../ui/SegmentedChoice'
import { LIST_VIEW, MAP_VIEW, SHOW_RECORDINGS_AS } from '../recordingsCopy'

const VIEWS: readonly { id: RecordingsView; label: string }[] = [
  { id: 'list', label: LIST_VIEW },
  { id: 'map', label: MAP_VIEW },
]

/** The control that shows the recordings as a list or on a map. */
export function ViewSwitch({
  view,
  onChange,
}: {
  view: RecordingsView
  onChange: (next: RecordingsView) => void
}) {
  // The phone pins the search field right above.
  const isUnderBar = useFrame() === 'phone'
  return (
    <SegmentedChoice
      label={SHOW_RECORDINGS_AS}
      segments={VIEWS}
      selected={view}
      onChange={onChange}
      fill
      isUnderBar={isUnderBar}
    />
  )
}
