import { useMemo, useRef, useState, type Ref } from 'react'
import { mergeRefs } from 'react-aria'
import { Button } from '../../ui/Button'
import { ErrorLine } from '../../ui/ErrorLine'
import type { MenuItem } from '../../ui/menuTypes'
import { useFocusAfterOverlay } from '../../ui/useFocusAfterOverlay'
import { useResetOnChange } from '../../ui/useResetOnChange'
import {
  FIRST_RECORDING_HINT,
  FIRST_RECORDING_TITLE,
  PASTE_LINK,
  RECORD,
  SEARCH_ONLINE,
} from './tuneMediaCopy'
import { LINK_RECORDING_ITEM } from './linkRecordingCopy'

// Two columns only while the longest label fits its half on one line; larger text stacks them.
// The container takes the labels' font size, so the query's em part follows the label at either
// density and its rem part the fixed padding and gap, with no measuring. An empty cell holds
// Record's place in two columns and leaves no blank row in one, so it shares the query.
const GRID = {
  container: '@container t-body',
  columns: 'grid grid-cols-1 gap-2 @min-[calc(11.2em_+_8.2rem)]:grid-cols-2',
  emptyCell: 'hidden @min-[calc(11.2em_+_8.2rem)]:block',
}

/**
 * An empty Recordings section's start card, the one way to add while there is nothing in it:
 * record, link a recording, paste a link, or search online. Search goes where the add menu's
 * Search goes, and refuses on tap while it needs a connection.
 */
export function FirstRecordingCard({
  recordAvailable,
  find,
  onRecord,
  onLinkRecording,
  onPaste,
  takesFocus = false,
  onFocused,
  linkRecordingRef,
}: {
  recordAvailable: boolean
  find: MenuItem
  onRecord: () => void
  onLinkRecording: () => void
  onPaste: () => void
  /** Moves focus to the first button, then calls `onFocused`. */
  takesFocus?: boolean
  onFocused?: () => void
  /** The Link Recording… button, which takes focus back as the Link Recording sheet closes. */
  linkRecordingRef?: Ref<HTMLButtonElement>
}) {
  const recordButton = useRef<HTMLButtonElement>(null)
  const linkRecordingButton = useRef<HTMLButtonElement>(null)
  const setLinkRecordingButton = useMemo(
    () => mergeRefs<HTMLButtonElement>(linkRecordingButton, linkRecordingRef),
    [linkRecordingRef],
  )
  useFocusAfterOverlay(
    () => (recordAvailable ? recordButton : linkRecordingButton).current,
    takesFocus,
    () => onFocused?.(),
  )
  // The reason follows the item, so it clears once the connection is back.
  const [pressed, setPressed] = useState(false)
  useResetOnChange(find.refused === undefined, () => setPressed(false))
  return (
    <div className="border-strong flex flex-col gap-3 rounded-(--radius) border-[1.5px] border-dashed p-5">
      <h3 className="t-heading">{FIRST_RECORDING_TITLE}</h3>
      <p className="t-secondary text-secondary">{FIRST_RECORDING_HINT}</p>
      <div className={GRID.container}>
        <div className={GRID.columns}>
          {recordAvailable ? (
            <Button
              ref={recordButton}
              variant="secondary"
              fullWidth
              glyph={<span aria-hidden className="bg-record size-3 shrink-0 rounded-full" />}
              label={RECORD}
              onPress={onRecord}
            />
          ) : (
            <div className={GRID.emptyCell} />
          )}
          <Button
            ref={setLinkRecordingButton}
            variant="secondary"
            fullWidth
            label={LINK_RECORDING_ITEM}
            onPress={onLinkRecording}
          />
          <Button variant="secondary" fullWidth label={PASTE_LINK} onPress={onPaste} />
          <Button
            variant="secondary"
            fullWidth
            label={SEARCH_ONLINE}
            onPress={() => {
              setPressed(true)
              if (find.refused === undefined) find.onPress()
            }}
          />
        </div>
      </div>
      <ErrorLine error={pressed ? find.refused : null} place="inline" />
    </div>
  )
}
