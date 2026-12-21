import type { RowGesture } from '../../ui/rowGestures'

export interface SelectionState {
  active: boolean
  selected: ReadonlySet<string>
  /** The selection without the last range, which the next range replaces. */
  base: ReadonlySet<string>
  anchor: string | null
  /** Started by a click or key on a row, so removing the last row ends it. */
  endsWhenEmpty: boolean
  drag: { startId: string; before: ReadonlySet<string>; selects: boolean } | null
}

export interface GestureRows {
  visibleIds: readonly string[]
  /** The tune open beside the list, which joins a selection that a gesture starts. */
  openId: string | null
  /** The same ids as a set, for a caller that holds one. */
  visible?: ReadonlySet<string>
}

const NO_IDS: ReadonlySet<string> = new Set()

export const EMPTY_SELECTION: SelectionState = {
  active: false,
  selected: NO_IDS,
  base: NO_IDS,
  anchor: null,
  endsWhenEmpty: false,
  drag: null,
}

function between(visibleIds: readonly string[], fromId: string, toId: string): string[] {
  const from = visibleIds.indexOf(fromId)
  const to = visibleIds.indexOf(toId)
  if (from < 0 || to < 0) return []
  return visibleIds.slice(Math.min(from, to), Math.max(from, to) + 1)
}

function onlyVisible(ids: ReadonlySet<string>, visible: ReadonlySet<string>): ReadonlySet<string> {
  return [...ids].every((id) => visible.has(id))
    ? ids
    : new Set([...ids].filter((id) => visible.has(id)))
}

function pruneDrag(
  drag: SelectionState['drag'],
  visible: ReadonlySet<string>,
): SelectionState['drag'] {
  if (drag === null || !visible.has(drag.startId)) return null
  const before = onlyVisible(drag.before, visible)
  return before === drag.before ? drag : { ...drag, before }
}

/**
 * Drops every id that is not visible, and a drag whose first row is gone. A prune that empties
 * the selection does not end it. Returns `state` itself when nothing changes.
 */
export function pruneSelection(
  state: SelectionState,
  visible: ReadonlySet<string>,
): SelectionState {
  if (
    state.selected.size === 0 &&
    state.base.size === 0 &&
    state.anchor === null &&
    state.drag === null
  ) {
    return state
  }
  const selected = onlyVisible(state.selected, visible)
  const base = onlyVisible(state.base, visible)
  const anchor = state.anchor !== null && visible.has(state.anchor) ? state.anchor : null
  const drag = pruneDrag(state.drag, visible)
  if (
    selected === state.selected &&
    base === state.base &&
    anchor === state.anchor &&
    drag === state.drag
  ) {
    return state
  }
  return { ...state, selected, base, anchor, drag }
}

/** Whether `gesture` turns selection on when it is off; every other one only continues it. */
export function startsSelection(gesture: RowGesture): boolean {
  switch (gesture.kind) {
    case 'toggle':
    case 'check':
    case 'range':
    case 'extend':
    case 'all':
      return true
    default:
      return false
  }
}

/** Opens the mode from a menu or a button. Never clears what is selected. */
export function enterSelection(state: SelectionState, firstId?: string): SelectionState {
  const selected =
    firstId === undefined || state.selected.has(firstId)
      ? state.selected
      : new Set([...state.selected, firstId])
  return {
    ...state,
    active: true,
    endsWhenEmpty: false,
    selected,
    base: firstId === undefined ? state.base : selected,
    anchor: firstId ?? state.anchor,
  }
}

/** Starts a selection of `selected` from a gesture, so removing its last row ends it. */
function started(state: SelectionState, selected: ReadonlySet<string>, anchor: string | null) {
  return {
    ...state,
    active: true,
    endsWhenEmpty: true,
    selected,
    base: selected,
    anchor,
    drag: null,
  }
}

function toggled(state: SelectionState, ids: readonly string[]): SelectionState {
  const selected = new Set(state.selected)
  for (const id of ids) {
    if (selected.has(id)) selected.delete(id)
    else selected.add(id)
  }
  if (selected.size === 0 && state.endsWhenEmpty) return EMPTY_SELECTION
  return { ...state, selected, base: selected, anchor: ids.at(-1) ?? state.anchor, drag: null }
}

/** The next selection after `gesture`: the one place that decides what a click, key, or drag does. */
export function applyGesture(
  current: SelectionState,
  gesture: RowGesture,
  rows: GestureRows,
): SelectionState {
  const { visibleIds, openId, visible = new Set(visibleIds) } = rows
  const state = pruneSelection(current, visible)
  const open = openId !== null && visible.has(openId) ? openId : null

  switch (gesture.kind) {
    case 'toggle':
    case 'check': {
      if (state.active) return toggled(state, [gesture.id])
      // The hover checkbox selects only its row; a modified click brings the open tune along.
      const selected = new Set([gesture.id])
      if (gesture.kind === 'toggle' && open !== null) selected.add(open)
      return started(state, selected, gesture.id)
    }
    case 'toggleEach':
      return state.active ? toggled(state, gesture.ids) : state
    case 'range': {
      if (!state.active) {
        const from = open ?? gesture.toId
        const range = new Set(between(visibleIds, from, gesture.toId))
        return { ...started(state, range, from), base: NO_IDS }
      }
      if (state.anchor === null) {
        const selected = new Set([...state.selected, gesture.toId])
        return { ...state, selected, base: selected, anchor: gesture.toId, drag: null }
      }
      const selected = new Set([...state.base, ...between(visibleIds, state.anchor, gesture.toId)])
      return { ...state, selected, drag: null }
    }
    case 'extend': {
      const range = between(visibleIds, gesture.fromId, gesture.toId)
      if (!state.active) {
        const base = new Set(open === null ? [] : [open])
        return { ...started(state, new Set([...base, ...range]), gesture.fromId), base }
      }
      // The focused row moves with each press, so the anchor stays where the range began.
      const anchor = state.anchor ?? gesture.fromId
      const base = state.anchor === null ? state.selected : state.base
      return {
        ...state,
        selected: new Set([...base, ...between(visibleIds, anchor, gesture.toId)]),
        base,
        anchor,
        drag: null,
      }
    }
    case 'all': {
      const selected = new Set(visibleIds)
      return state.active
        ? { ...state, selected, base: selected, anchor: null, drag: null }
        : started(state, selected, null)
    }
    case 'dragStart': {
      if (!state.active) return state
      const selects = !state.selected.has(gesture.id)
      const selected = new Set(state.selected)
      if (selects) selected.add(gesture.id)
      else selected.delete(gesture.id)
      return {
        ...state,
        selected,
        base: selected,
        anchor: gesture.id,
        drag: { startId: gesture.id, before: state.selected, selects },
      }
    }
    case 'dragTo': {
      const { drag } = state
      if (drag === null) return state
      const reached = between(visibleIds, drag.startId, gesture.id)
      const selected = new Set(drag.before)
      for (const id of reached) {
        if (drag.selects) selected.add(id)
        else selected.delete(id)
      }
      return { ...state, selected, base: selected }
    }
    case 'dragEnd':
      return state.drag === null ? state : { ...state, drag: null }
  }
}
