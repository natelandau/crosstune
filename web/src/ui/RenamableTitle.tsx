import { SquarePen } from 'lucide-react'
import { useEffect, useRef, useState, type ReactNode } from 'react'
import { usePaneTitleLine } from '../layout/ColumnTitle'
import { useStampedDensity } from '../platform/density'
import { IconButton } from './IconButton'
import { useLatest } from './useLatest'

/** The title's Rename button, named with the title it renames. */
export const EDIT_TITLE = 'Rename'

/**
 * The title a commit saves, or null when it saves nothing: an emptied field, the title as it
 * shows, or `standIn`, the text an unnamed item's field opened with.
 */
function committedTitle(
  typed: string,
  shown: string | undefined,
  standIn: string | null,
): string | null {
  const next = typed.trim()
  return next && next !== shown && next !== standIn ? next : null
}

/**
 * A page's title, selectable, that renames in place. A click that selects nothing turns it into
 * a field, as does the Rename button beside it with a pointer, which shows on hover and focus.
 * Touch has no Rename button, since a tap on the title renames it and a button there wraps most
 * titles. Enter or leaving saves, Escape restores, and an
 * emptied title restores the shown one rather than saving. Use it for any page whose title the
 * person can rename.
 */
export function RenamableTitle({
  title,
  isNamed = true,
  onRename,
  fieldLabel,
  maxLength,
  editable = true,
  active = false,
  placeholder,
  transitionName,
  paneFocus = false,
  trailing,
}: {
  /** The title as it shows; undefined while it is unknown. */
  title: string | undefined
  /**
   * False for an item with no name of its own, whose `title` is a stand-in such as its date. A
   * commit that leaves the stand-in as the field started then saves nothing, so the item stays
   * unnamed even if the stand-in changes while the field is open.
   */
  isNamed?: boolean
  onRename: (title: string) => void
  /** The field's accessible name. */
  fieldLabel: string
  maxLength: number
  editable?: boolean
  /** True claims the pane bar's title line, which a page held off screen leaves alone. */
  active?: boolean
  /** Read in place of the title, hidden, while the title is unknown. */
  placeholder?: string
  /** The view-transition name the heading carries, for a title that morphs from a row. */
  transitionName?: string
  /** Lets the page hand focus to the heading with no ring, as on a fresh open. */
  paneFocus?: boolean
  /** Set at the row's end, centered on the title's first line. */
  trailing?: ReactNode
}) {
  const heading = useRef<HTMLHeadingElement>(null)
  const renameButton = useStampedDensity() !== 'touch'
  usePaneTitleLine(heading, active)
  const [draft, setDraft] = useState<string | null>(null)
  const rename = useRef<HTMLButtonElement>(null)
  // The text the field opened with, which an unnamed item never saves.
  const opened = useRef('')
  // Set as Enter or Escape ends the edit, so focus returns to the Rename button, or with none
  // to the title it renamed.
  const refocus = useRef(false)
  // Enter ends the edit and unmounts the field, which can also fire its blur.
  const settled = useRef(false)

  const editing = draft !== null
  useEffect(() => {
    if (editing || !refocus.current) return
    refocus.current = false
    const target = rename.current ?? heading.current
    target?.focus()
  }, [editing])

  // An unnamed item's stand-in, as the field opened with it, is never saved as its name.
  const standIn = () => (isNamed ? null : opened.current)

  const finish = (save: boolean, returnFocus: boolean) => {
    if (settled.current || draft === null) return
    settled.current = true
    const next = committedTitle(draft, title, standIn())
    if (save && next) onRename(next)
    setDraft(null)
    refocus.current = returnFocus
  }

  // A page that goes with the field still open, as Back by keyboard does with no blur, saves
  // the typed title as a blur would.
  const unsaved = useLatest({ draft, title, standIn, onRename })
  useEffect(
    () => () => {
      const { draft: typed, title: shown, standIn: unnamed, onRename: save } = unsaved.current
      if (settled.current || typed === null) return
      const next = committedTitle(typed, shown, unnamed())
      if (next) save(next)
    },
    [unsaved],
  )

  const start = () => {
    if (!title) return
    settled.current = false
    opened.current = title
    setDraft(title)
  }

  const focusable = paneFocus || !renameButton
  return (
    <div className="group flex items-start gap-1">
      {/* The heading keeps its place under the field, so the pane bar's watch on it holds. */}
      {/* The column shrinks below the longest word, which the heading breaks to fit. */}
      <div className="t-page-title grid min-w-0 flex-1 grid-cols-[minmax(0,1fr)]">
        <h1
          ref={heading}
          // Takes focus back from the field where no Rename button shows, without a tab stop.
          tabIndex={focusable ? -1 : undefined}
          data-pane-focus={paneFocus ? '' : undefined}
          onClick={
            editable
              ? // A drag that selects the title's text is reading it, not renaming it.
                () => {
                  if (window.getSelection()?.isCollapsed ?? true) start()
                }
              : undefined
          }
          className={`wrap-anywhere [grid-area:1/1] ${title ? 't-page-title select-text' : 'sr-only'} ${editing ? 'invisible' : ''}`}
          style={transitionName ? { viewTransitionName: transitionName } : undefined}
        >
          {title || placeholder}
        </h1>
        {editing && (
          <input
            aria-label={fieldLabel}
            value={draft}
            maxLength={maxLength}
            enterKeyHint="done"
            autoFocus
            onFocus={(event) => event.currentTarget.select()}
            onChange={(event) => setDraft(event.target.value)}
            onKeyDown={(event) => {
              if (event.key === 'Enter') {
                event.preventDefault()
                finish(true, true)
              } else if (event.key === 'Escape') {
                event.preventDefault()
                event.stopPropagation()
                finish(false, true)
              }
            }}
            onBlur={() => finish(true, false)}
            className="t-page-title bg-page-translucent -mx-1.5 min-w-0 rounded-(--radius) px-1.5 [grid-area:1/1]"
            // Over the field size the touch layout sets, so the field matches the title it covers.
            style={{ fontSize: 'inherit' }}
          />
        )}
      </div>
      {editable && renameButton && title && !editing && (
        <span
          data-rename
          className="shrink-0 opacity-0 group-hover:opacity-100 has-focus-visible:opacity-100"
        >
          <IconButton
            ref={rename}
            icon={SquarePen}
            label={`${EDIT_TITLE} ${title}`}
            onPress={start}
          />
        </span>
      )}
      {trailing && (
        <div className="t-page-title ms-auto flex h-[1lh] shrink-0 items-center">{trailing}</div>
      )}
    </div>
  )
}
