import { Navigation } from 'lucide-react'
import { useEffect, useImperativeHandle, useRef, type ReactNode, type Ref } from 'react'
import { IconButton } from '../../../ui/IconButton'
import type { DevicePoint } from '../../../ui/mapRegionSession'
import { focusPaneTarget, isFocusLost } from '../../../ui/paneFocus'
import { LocationNote } from '../../capture/LocationNote'
import {
  MAP_LOCATION_NOTE_BODY,
  MAP_LOCATION_NOTE_TITLE,
  SHOW_MY_LOCATION,
} from '../recordingsCopy'
import { FLOATING } from './floating'
import { usePositionButton } from './usePositionButton'

export interface MapControlsHandle {
  /** Takes the position button's note or message away. */
  dismiss: () => void
}

/**
 * The row of controls that floats over the top of the recordings map: the position button, with
 * the note and the messages that belong to it, between the map's other controls.
 */
export function MapControls({
  ref,
  isMapShown,
  isUnderToolbar,
  leading,
  trailing,
  trailingRef,
  noteMaxHeight,
  onPosition,
}: {
  ref?: Ref<MapControlsHandle>
  /** False leaves the position button out, since there is no map to move. */
  isMapShown: boolean
  /** Starts the row lower, under the screen's own buttons. */
  isUnderToolbar: boolean
  /** At the start of the row. */
  leading: ReactNode
  /** Under the position button, at the end of the row. */
  trailing: ReactNode
  /** On the position button and what is under it, to measure how much of the map they cover. */
  trailingRef: Ref<HTMLDivElement>
  noteMaxHeight: number
  /** Takes each position that a press of the button finds. */
  onPosition: (point: DevicePoint) => void
}) {
  const position = usePositionButton(onPosition)
  const positionButton = useRef<HTMLButtonElement>(null)
  const noteTitle = useRef<HTMLHeadingElement>(null)
  const { showsNote, dismiss } = position
  useImperativeHandle(ref, () => ({ dismiss }))
  const showedNote = useRef(showsNote)
  useEffect(() => {
    if (showedNote.current === showsNote) return
    showedNote.current = showsNote
    if (showsNote && noteTitle.current) focusPaneTarget(noteTitle.current)
    else if (!showsNote && isFocusLost()) positionButton.current?.focus({ preventScroll: true })
  }, [showsNote])

  return (
    <div
      className={`pointer-events-none absolute start-3 end-[max(0.75rem,env(safe-area-inset-right))] z-10 flex items-start gap-2 ${isUnderToolbar ? 'top-15' : 'top-3'}`}
    >
      <div className="flex min-w-0 flex-1 flex-wrap items-start gap-2">
        {leading}
        {isMapShown && (
          <div
            className="pointer-events-auto ms-auto max-w-80 overflow-y-auto rounded-(--radius) shadow-(--shadow-float) empty:hidden"
            style={{ maxHeight: `calc(${noteMaxHeight}px - ${isUnderToolbar ? '3rem' : '0rem'})` }}
          >
            {showsNote && (
              <LocationNote
                title={MAP_LOCATION_NOTE_TITLE}
                body={MAP_LOCATION_NOTE_BODY}
                isAsking={position.isAsking}
                onContinue={position.proceed}
                titleRef={noteTitle}
              />
            )}
            {position.message !== null && (
              <p role="alert" className="t-secondary bg-surface text-primary p-4">
                {position.message}
              </p>
            )}
          </div>
        )}
      </div>
      <div ref={trailingRef} className="pointer-events-auto flex shrink-0 flex-col items-end gap-2">
        {isMapShown && (
          <div className={FLOATING}>
            <IconButton
              ref={positionButton}
              icon={Navigation}
              label={SHOW_MY_LOCATION}
              showDone={false}
              onPress={position.press}
            />
          </div>
        )}
        {trailing}
      </div>
    </div>
  )
}
