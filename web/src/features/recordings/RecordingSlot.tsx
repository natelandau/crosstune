import { keepPress } from '../../ui/keepPress'
import { ActionSlot, RecordingControlGlyph, SlotButton } from '../../ui/rowGlyphs'
import { downloadingName, slotName } from './recordingNames'
import type { RowControl } from './recordingRow'

/**
 * A recording row's play control: the download under way, the button that plays, stops, or
 * downloads, or an empty slot that holds the column so every row's title starts at the same
 * place. Use it for every row that plays a recording, so each reads and names the same.
 */
export function RecordingSlot({
  control,
  offline,
  title,
  onPress,
  keepFromRow = false,
  ...attributes
}: {
  control: RowControl
  /** A download offered while offline. */
  offline: boolean
  /** The recording's title, which names the control. */
  title: string
  /** What a press does; undefined when the slot holds no control. */
  onPress: (() => void) | undefined
  /** Keeps a press on the control from also acting on a row whose own press does something. */
  keepFromRow?: boolean
} & { [attribute: `data-${string}`]: boolean | string | undefined }) {
  const glyph = <RecordingControlGlyph control={control} offline={offline} />
  if (control === 'downloading') {
    return (
      <ActionSlot {...attributes} role="status" aria-label={downloadingName(title)}>
        {glyph}
      </ActionSlot>
    )
  }
  if (!onPress || control === 'none') return <ActionSlot />
  return (
    <span {...(keepFromRow ? keepPress : undefined)} {...attributes} className="contents">
      <SlotButton name={slotName(control, title)} onPress={onPress}>
        {glyph}
      </SlotButton>
    </span>
  )
}
