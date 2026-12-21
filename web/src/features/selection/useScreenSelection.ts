import { useEffect, useLayoutEffect, useRef, type RefObject } from 'react'
import type { RowGesture, SelectionMenu } from '../../ui/rowGestures'
import { startsSelection } from './applyGesture'
import { selectionMenuEntries, type SelectionButton } from './selectionButton'
import { selectedTitle } from './selectionCopy'
import { useSelectionMode, type SelectionMode } from './useSelectionMode'
import { useLatest } from '../../ui/useLatest'
import { useBackEntry } from '../../ui/backEntries'
import { useOverlayOpen } from '../../ui/overlayClaim'
import { useBackGuard } from '../../layout/backGuard'
import { useHoldShellBars } from '../../layout/shellBars'
import { useScopeShown } from '../../ui/ShownScope'

/**
 * Tells the shell while `mode` is on, and holds the mode on the back stack, so a device back or
 * Escape leaves it once every overlay over it has closed. The browser's Back leaves it too, and so
 * does a page that covers the list. Cmd-A or Ctrl-A selects every row, unless an overlay holds
 * the keyboard.
 */
export function useSelectionShell(mode: SelectionMode): void {
  const { active } = mode
  const overlayOpenRef = useLatest(useOverlayOpen())
  const onKeyDownRef = useLatest(mode.onKeyDown)
  useBackEntry({ layer: 'screen', back: mode.exit }, active)

  useHoldShellBars('selection', active)

  // A page that covers the list ends the mode, which would go on out of sight. Until that lands,
  // a hidden mode never holds Back, which belongs to the page on top.
  const shown = useScopeShown()
  const { exit } = mode
  useBackGuard({ holds: (byApp) => active && shown && !byApp, onHeld: exit })
  useLayoutEffect(() => {
    if (active && !shown) exit()
  }, [active, shown, exit])

  useEffect(() => {
    if (!active) return
    const onKeyDown = (event: KeyboardEvent) => {
      // Escape steps out through the back stack, in order with every overlay above the mode.
      if (event.key === 'Escape' || overlayOpenRef.current) return
      onKeyDownRef.current(event)
    }
    window.addEventListener('keydown', onKeyDown, true)
    return () => window.removeEventListener('keydown', onKeyDown, true)
  }, [active, overlayOpenRef, onKeyDownRef])
}

/** `useSelectionMode` over a screen's rows, with the shell told while it is on. */
export function useScreenSelection(
  visibleIds: readonly string[],
  options: { onEnter?: () => void } = {},
): SelectionMode {
  const mode = useSelectionMode(visibleIds, options)
  useSelectionShell(mode)
  return mode
}

/** What a list of rows takes to select them, spread on its `RowList`. */
export interface SelectionRowListProps {
  onRowGesture: (gesture: RowGesture) => void
  selectionMenu: SelectionMenu
  /** Present while selecting, when the list must take no other selection or action. */
  selectionMode?: 'multiple'
  selectionBehavior?: 'toggle'
  selectedKeys?: ReadonlySet<string>
}

export interface SelectionList {
  /** On the screen's More trigger, where Select tunes opens the mode. */
  moreRef: RefObject<HTMLButtonElement | null>
  /** On an element holding the rows, whose grid gives focus back to its focused row. */
  rowsRef: RefObject<HTMLDivElement | null>
  /** Opens the mode from More. */
  fromMore: () => void
  /** Opens the mode from a row's menu, with that row selected. */
  fromRow: (id: string) => void
  /**
   * Puts focus back where the mode was opened from: the list that now holds the row it was
   * opened on, else the first list, else More. While the mode is on, its bar has More's place,
   * so a mode opened from More returns focus to the first list.
   */
  restore: () => void
  rowListProps: SelectionRowListProps
}

/** The row a gesture leaves the keyboard on; null for one that acts on no single row. */
function gestureRowId(gesture: RowGesture): string | null {
  if ('toId' in gesture) return gesture.toId
  return 'id' in gesture ? gesture.id : null
}

/**
 * Joins a screen's rows to its selection, and remembers where the mode was opened from, so
 * leaving it can return focus there.
 * @param buttons The selection bar's buttons, whose actions a selected row's menu shows too.
 * @param openId The row of the tune open beside the list, which joins a selection that a gesture
 * starts.
 */
export function useSelectionList(
  mode: SelectionMode,
  { buttons, openId }: { buttons: readonly SelectionButton[]; openId: string | null },
): SelectionList {
  const moreRef = useRef<HTMLButtonElement>(null)
  const rowsRef = useRef<HTMLDivElement>(null)
  // Null when the mode was opened from More. A row id is null when the whole list opened it.
  const from = useRef<{ rowId: string | null } | null>(null)
  const restore = () => {
    const rows = rowsRef.current
    const rowId = from.current?.rowId ?? null
    const row =
      rowId === null ? null : rows?.querySelector(`[role="row"][data-key="${CSS.escape(rowId)}"]`)
    const firstGrid = rows?.querySelector<HTMLElement>('[role="grid"]')
    const grid = from.current && (row?.closest<HTMLElement>('[role="grid"]') ?? firstGrid)
    // A long list fills the pane, and focus would scroll the title above it away.
    ;(grid ?? moreRef.current ?? firstGrid)?.focus({ preventScroll: true })
  }
  return {
    moreRef,
    rowsRef,
    fromMore: () => {
      from.current = null
      mode.enter()
    },
    fromRow: (id) => {
      from.current = { rowId: id }
      mode.enter(id)
    },
    restore,
    rowListProps: {
      onRowGesture: (gesture) => {
        if (!mode.active && startsSelection(gesture)) {
          from.current = { rowId: gestureRowId(gesture) }
        }
        mode.gesture(gesture, openId)
      },
      selectionMenu: {
        label: selectedTitle(mode.selection.count),
        items: selectionMenuEntries(buttons),
        restoreFocus: restore,
      },
      ...(mode.active && {
        selectionMode: 'multiple',
        selectionBehavior: 'toggle',
        selectedKeys: mode.selected,
      }),
    },
  }
}
