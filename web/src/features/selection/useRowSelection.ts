import { useCallback, useMemo, useState } from 'react'
import type { RowGesture } from '../../ui/rowGestures'
import { useLatest } from '../../ui/useLatest'
import {
  applyGesture,
  EMPTY_SELECTION,
  enterSelection,
  pruneSelection,
  startsSelection,
  type SelectionState,
} from './applyGesture'

/** What a selection bar and a screen's actions read. */
export interface RowSelection {
  count: number
  /** How many rows are visible to select. */
  total: number
  isSelected: (id: string) => boolean
  /** Selects every visible row, or none once they all are. */
  toggleAll: () => void
}

export interface RowSelectionState extends RowSelection {
  /** Whether the selection is on. Leaving it clears every row. */
  active: boolean
  selected: ReadonlySet<string>
  allSelected: boolean
  /** Turns the selection on, with `firstId` selected when given. Never clears. */
  enter: (firstId?: string) => void
  /** Turns the selection off and clears it. */
  exit: () => void
  /** Applies what the user did to a row. `openId` is the tune open beside the list. */
  gesture: (gesture: RowGesture, openId?: string | null) => void
  toggle: (id: string) => void
  selectAll: () => void
  clear: () => void
}

/**
 * The rows selected on a screen, by id. The selection only ever holds visible rows, so an
 * action never reaches a row the user cannot see. `onEnter` runs before the selection turns on,
 * however it does.
 */
export function useRowSelection(
  visibleIds: readonly string[],
  { onEnter }: { onEnter?: () => void } = {},
): RowSelectionState {
  const [raw, setState] = useState<SelectionState>(EMPTY_SELECTION)
  const visible = useMemo(() => new Set(visibleIds), [visibleIds])
  const rowsRef = useLatest({ visibleIds, visible })
  const onEnterRef = useLatest(onEnter)

  // Pruned here, in render, so no render shows a row that left. Stored too, so a row that
  // returns later does not come back selected.
  const state = pruneSelection(raw, visible)
  if (state !== raw) setState(state)
  const activeRef = useLatest(state.active)

  const gesture = useCallback(
    (next: RowGesture, openId: string | null = null) => {
      if (!activeRef.current && startsSelection(next)) onEnterRef.current?.()
      const rows = { ...rowsRef.current, openId }
      // An updater, so two gestures before a render, as a fast drag sends, both apply.
      setState((current) => applyGesture(current, next, rows))
    },
    [activeRef, onEnterRef, rowsRef],
  )
  const enter = useCallback(
    (firstId?: string) => {
      onEnterRef.current?.()
      setState((current) => enterSelection(current, firstId))
    },
    [onEnterRef],
  )
  const exit = useCallback(() => setState(EMPTY_SELECTION), [])
  const toggle = useCallback((id: string) => gesture({ kind: 'toggle', id }), [gesture])
  const selectAll = useCallback(() => gesture({ kind: 'all' }), [gesture])
  const clear = useCallback(() => {
    setState(({ active, endsWhenEmpty }) => ({ ...EMPTY_SELECTION, active, endsWhenEmpty }))
  }, [])

  const { selected } = state
  const allSelected = visible.size > 0 && selected.size === visible.size
  const isSelected = useCallback((id: string) => selected.has(id), [selected])
  const toggleAll = useCallback(
    () => (allSelected ? clear() : selectAll()),
    [allSelected, clear, selectAll],
  )

  return {
    active: state.active,
    selected,
    count: selected.size,
    total: visible.size,
    allSelected,
    isSelected,
    toggle,
    selectAll,
    clear,
    toggleAll,
    enter,
    exit,
    gesture,
  }
}
