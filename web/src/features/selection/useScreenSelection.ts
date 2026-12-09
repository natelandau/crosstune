import { useEffect, useRef, type RefObject } from 'react'
import { useSelectionMode, type SelectionMode } from './useSelectionMode'
import { useLatest } from '../../ui/useLatest'
import { useBackEntry } from '../../ui/backEntries'
import { useOverlayOpen } from '../../ui/overlayClaim'
import { useHoldShellBars } from '../../layout/shellBars'

/**
 * Tells the shell while `mode` is on, and holds the mode on the back stack, so a device back or
 * Escape leaves it once every overlay over it has closed. Cmd-A or Ctrl-A selects every row,
 * unless an overlay holds the keyboard.
 */
export function useSelectionShell(mode: SelectionMode): void {
  const { active } = mode
  const overlayOpenRef = useLatest(useOverlayOpen())
  const onKeyDownRef = useLatest(mode.onKeyDown)
  useBackEntry({ layer: 'screen', back: mode.exit }, active)

  useHoldShellBars('selection', active)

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

export interface SelectionReturn {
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
   * opened on, else the first list, else More.
   */
  restore: () => void
}

/** Remembers where a screen's selection was opened from, so leaving it can return focus there. */
export function useSelectionReturn(mode: SelectionMode): SelectionReturn {
  const moreRef = useRef<HTMLButtonElement>(null)
  const rowsRef = useRef<HTMLDivElement>(null)
  // The row id when the mode was opened from a row's menu, null when from More.
  const fromId = useRef<string | null>(null)
  return {
    moreRef,
    rowsRef,
    fromMore: () => {
      fromId.current = null
      mode.enter()
    },
    fromRow: (id) => {
      fromId.current = id
      mode.enter(id)
    },
    restore: () => {
      const rows = rowsRef.current
      const id = fromId.current
      const grid =
        id === null || !rows
          ? undefined
          : (rows
              .querySelector(`[role="row"][data-key="${CSS.escape(id)}"]`)
              ?.closest<HTMLElement>('[role="grid"]') ??
            rows.querySelector<HTMLElement>('[role="grid"]'))
      ;(grid ?? moreRef.current)?.focus()
    },
  }
}
