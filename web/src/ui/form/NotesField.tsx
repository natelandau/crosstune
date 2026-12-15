import { useEffect, useRef, useState } from 'react'
import { blankToNull } from '../../text/blank'
import { Button } from '../Button'
import { DONE } from '../confirmCopy'
import { ErrorLine } from '../ErrorLine'
import { latestSaveQueue } from '../latestSaveQueue'
import { useAction } from '../useAction'
import { useLatest } from '../useLatest'
import { TextField } from './TextField'

export const WRITE_A_NOTE = 'Write a note…'
/** Under the notes while they are edited, since nothing else says the words are kept. */
export const NOTES_SAVE_HINT = 'Saves as you type'

/**
 * An item's notes, typed straight into its page. Changes save as they are typed, one save at a
 * time, each through the `onSave` of the render that took the keystroke, so a save never lands
 * on another item. `onEditEnd` runs once per visit to the field that changed the notes, as the
 * field is left. While focus is in the field, a line under it says the words are kept, and its
 * Done leaves the field.
 */
export function NotesField({
  label,
  notes,
  onSave,
  limit,
  onEditEnd,
}: {
  /** The field's accessible name. */
  label: string
  /** The stored notes. */
  notes: string | null
  /** Stores the notes, null when blank. */
  onSave: (notes: string | null) => Promise<void>
  /** The most characters the notes hold. */
  limit: number
  onEditEnd?: () => void
}) {
  const { error, run } = useAction()
  // What was typed, kept while the field has focus so a save echoing back never moves the
  // caret; unfocused, the field follows the stored notes once they change.
  const [typed, setTyped] = useState<string | null>(null)
  const [focused, setFocused] = useState(false)
  const [seen, setSeen] = useState(notes)
  if (seen !== notes) {
    setSeen(notes)
    if (!focused) setTyped(null)
  }
  const atFocus = useRef<string | null>(null)
  const [enqueueSave] = useState(latestSaveQueue)

  const report = (text: string | null) => {
    const started = atFocus.current
    atFocus.current = null
    if (text === null || started === null || blankToNull(text) === blankToNull(started)) return
    onEditEnd?.()
  }

  const reportRef = useLatest(() => report(typed))
  // Leaving the page with the field focused fires no blur.
  useEffect(() => () => reportRef.current(), [reportRef])

  const change = (text: string) => {
    setTyped(text)
    const next = enqueueSave(() => onSave(blankToNull(text)))
    if (next) run(() => next)
  }

  // Focus anywhere in the notes, Done included, so a keyboard reaching Done keeps the line.
  const [editing, setEditing] = useState(false)

  return (
    <div
      onFocus={() => setEditing(true)}
      onBlur={(event) => {
        if (!event.currentTarget.contains(event.relatedTarget)) setEditing(false)
      }}
    >
      <div className="bg-surface rounded-(--radius)">
        <TextField
          label={label}
          standalone
          multiline
          grow
          placeholder={WRITE_A_NOTE}
          maxLength={limit}
          value={typed ?? notes ?? ''}
          onChange={change}
          onFocusChange={(next) => {
            setFocused(next)
            if (next) {
              // What the field shows, which leads the stored notes while a save is landing.
              atFocus.current = typed ?? notes ?? ''
              return
            }
            report(typed)
            // Saves still landing hand the field back once the stored notes change.
            if (typed === null || blankToNull(typed) === notes) setTyped(null)
          }}
        />
      </div>
      {editing && (
        <div className="flex items-center justify-between gap-3 pt-1">
          <p className="t-caption text-secondary font-normal">{NOTES_SAVE_HINT}</p>
          <Button
            label={DONE}
            // Focus stays in the field through a press, so its blur cannot hide Done before the
            // press lands.
            preventFocusOnPress
            onPress={() => {
              if (document.activeElement instanceof HTMLElement) document.activeElement.blur()
            }}
          />
        </div>
      )}
      <ErrorLine error={error} place="inline" />
    </div>
  )
}
