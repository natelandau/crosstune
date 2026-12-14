import { useRef, useState } from 'react'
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

// An empty cell holds its place in two columns and leaves no blank row in one.
const EMPTY_CELL = 'hidden @min-[18rem]:block'

/**
 * An empty Recordings section's start card, the one way to add while there is nothing in it:
 * record, paste a link, or search online. The grid keeps a place for Link Recording…, left empty
 * until that choice ships. Search goes where the add menu's Search goes, and refuses on tap
 * while it needs a connection.
 */
export function FirstRecordingCard({
  recordAvailable,
  find,
  onRecord,
  onPaste,
  takesFocus = false,
  onFocused,
}: {
  recordAvailable: boolean
  find: MenuItem
  onRecord: () => void
  onPaste: () => void
  /** Moves focus to the first button, then calls `onFocused`. */
  takesFocus?: boolean
  onFocused?: () => void
}) {
  const firstButton = useRef<HTMLButtonElement>(null)
  useFocusAfterOverlay(
    () => firstButton.current,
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
      {/* Two columns only while the longest label fits its half on one line; larger text
          stacks them. A query on the width in rem tracks the text size with no measuring. */}
      <div className="@container">
        <div className="grid grid-cols-1 gap-2 @min-[18rem]:grid-cols-2">
          {recordAvailable ? (
            <Button
              ref={firstButton}
              variant="secondary"
              fullWidth
              glyph={<span aria-hidden className="bg-record size-3 shrink-0 rounded-full" />}
              label={RECORD}
              onPress={onRecord}
            />
          ) : (
            <div className={EMPTY_CELL} />
          )}
          {/* Holds the place of Link Recording…, a button not built yet, so the grid keeps its
              shape when it ships. */}
          <div className={EMPTY_CELL} />
          <Button
            ref={recordAvailable ? undefined : firstButton}
            variant="secondary"
            fullWidth
            label={PASTE_LINK}
            onPress={onPaste}
          />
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
