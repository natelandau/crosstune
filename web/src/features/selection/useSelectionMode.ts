import { useCallback } from 'react'
import type { RowGesture } from '../../ui/rowGestures'
import { isTextEntry } from '../../ui/keyTarget'
import { useRowSelection, type RowSelection } from './useRowSelection'

/** The parts of a key event the mode reads; a DOM event and a React one both carry them. */
export type SelectionKey = Pick<
  KeyboardEvent,
  'key' | 'metaKey' | 'ctrlKey' | 'preventDefault' | 'target'
>

export interface SelectionMode {
  active: boolean
  /** Opens the mode, with `firstId` already selected when given. Entering never clears. */
  enter: (firstId?: string) => void
  exit: () => void
  /** Only ever visible ids: one that leaves the screen leaves the selection too. */
  selected: ReadonlySet<string>
  toggle: (id: string) => void
  /**
   * Applies what the user did to a row. `openId` is the tune open beside the list, which joins
   * a selection that this gesture starts.
   */
  gesture: (gesture: RowGesture, openId?: string | null) => void
  /**
   * Escape leaves the mode; Cmd-A or Ctrl-A selects every visible id. A key typed in a field
   * is left to the field.
   */
  onKeyDown: (event: SelectionKey) => void
  /** The same selection, with the counts a toolbar reads. */
  selection: RowSelection
}

/**
 * Selection mode over a screen of tune rows: whether it is on and which rows are in it. Where
 * focus goes, and whether an open overlay holds the keys, belong to the app that hosts it.
 *
 * `onEnter` runs before the mode opens, however it opens, for a caller with an open swipe row
 * to close first.
 */
export function useSelectionMode(
  visibleIds: readonly string[],
  options: { onEnter?: () => void } = {},
): SelectionMode {
  const selection = useRowSelection(visibleIds, options)
  const { active, selected, enter, exit, gesture, toggle, selectAll } = selection

  const onKeyDown = useCallback(
    (event: SelectionKey) => {
      if (!active || isTextEntry(event.target)) return
      if (event.key === 'Escape') {
        exit()
      } else if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'a') {
        event.preventDefault()
        // Never toggleAll: the one key that means "everything" must not also mean "nothing".
        selectAll()
      }
    },
    [active, exit, selectAll],
  )

  return {
    active,
    enter,
    exit,
    selected,
    toggle,
    gesture,
    onKeyDown,
    selection,
  }
}
