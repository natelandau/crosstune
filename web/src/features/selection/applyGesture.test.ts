import { describe, expect, it } from 'vitest'
import type { RowGesture } from '../../ui/rowGestures'
import { applyGesture, EMPTY_SELECTION, type SelectionState } from './applyGesture'

const VISIBLE = ['a', 'b', 'c', 'd', 'e']

function on(init: {
  selected: string[]
  anchor?: string | null
  endsWhenEmpty?: boolean
}): SelectionState {
  return {
    ...EMPTY_SELECTION,
    active: true,
    selected: new Set(init.selected),
    base: new Set(init.selected),
    anchor: init.anchor ?? null,
    endsWhenEmpty: init.endsWhenEmpty ?? false,
  }
}

function run(
  start: SelectionState,
  gestures: RowGesture[],
  rows: { visibleIds?: readonly string[]; openId?: string | null } = {},
): SelectionState {
  return gestures.reduce(
    (state, gesture) =>
      applyGesture(state, gesture, {
        visibleIds: rows.visibleIds ?? VISIBLE,
        openId: rows.openId ?? null,
      }),
    start,
  )
}

interface Row {
  name: string
  start: SelectionState
  gestures: RowGesture[]
  rows?: { visibleIds?: readonly string[]; openId?: string | null }
  selected: string[]
  anchor: string | null
  active?: boolean
}

const ROWS: Row[] = [
  {
    name: 'toggle joins the open tune when it starts the selection',
    start: EMPTY_SELECTION,
    gestures: [{ kind: 'toggle', id: 'a' }],
    rows: { openId: 'c' },
    selected: ['a', 'c'],
    anchor: 'a',
  },
  {
    name: 'toggle of the open tune selects only it',
    start: EMPTY_SELECTION,
    gestures: [{ kind: 'toggle', id: 'c' }],
    rows: { openId: 'c' },
    selected: ['c'],
    anchor: 'c',
  },
  {
    name: 'toggle with no tune open',
    start: EMPTY_SELECTION,
    gestures: [{ kind: 'toggle', id: 'a' }],
    selected: ['a'],
    anchor: 'a',
  },
  {
    name: 'toggle while on leaves the open tune out',
    start: on({ selected: ['a'], anchor: 'a' }),
    gestures: [{ kind: 'toggle', id: 'b' }],
    rows: { openId: 'c' },
    selected: ['a', 'b'],
    anchor: 'b',
  },
  {
    name: 'a toggle of several rows changes each, and ends only if all are gone',
    start: on({ selected: ['a'], anchor: 'a', endsWhenEmpty: true }),
    gestures: [{ kind: 'toggleEach', ids: ['a', 'b', 'c'] }],
    selected: ['b', 'c'],
    anchor: 'c',
  },
  {
    name: 'check selects only that row, not the open tune',
    start: EMPTY_SELECTION,
    gestures: [{ kind: 'check', id: 'a' }],
    rows: { openId: 'c' },
    selected: ['a'],
    anchor: 'a',
  },
  {
    name: 'range starts from the open tune',
    start: EMPTY_SELECTION,
    gestures: [{ kind: 'range', toId: 'd' }],
    rows: { openId: 'b' },
    selected: ['b', 'c', 'd'],
    anchor: 'b',
  },
  {
    name: 'range with no tune open selects its own row',
    start: EMPTY_SELECTION,
    gestures: [{ kind: 'range', toId: 'd' }],
    selected: ['d'],
    anchor: 'd',
  },
  {
    name: 'range with the open tune not visible selects its own row',
    start: EMPTY_SELECTION,
    gestures: [{ kind: 'range', toId: 'd' }],
    rows: { openId: 'zz' },
    selected: ['d'],
    anchor: 'd',
  },
  {
    name: 'extend joins the open tune',
    start: EMPTY_SELECTION,
    gestures: [{ kind: 'extend', fromId: 'c', toId: 'd' }],
    rows: { openId: 'a' },
    selected: ['a', 'c', 'd'],
    anchor: 'c',
  },
  {
    name: 'extend with the focused row moving keeps the anchor and shortens',
    start: EMPTY_SELECTION,
    gestures: [
      { kind: 'extend', fromId: 'b', toId: 'c' },
      { kind: 'extend', fromId: 'c', toId: 'd' },
      { kind: 'extend', fromId: 'd', toId: 'c' },
    ],
    selected: ['b', 'c'],
    anchor: 'b',
  },
  {
    name: 'extend while on keeps rows selected before the range',
    start: on({ selected: ['a', 'e'], anchor: 'e' }),
    gestures: [
      { kind: 'toggle', id: 'b' },
      { kind: 'extend', fromId: 'b', toId: 'c' },
      { kind: 'extend', fromId: 'c', toId: 'd' },
    ],
    selected: ['a', 'b', 'c', 'd', 'e'],
    anchor: 'b',
  },
  {
    name: 'extend while on with no anchor starts from the focused row',
    start: on({ selected: ['a'], anchor: null }),
    gestures: [
      { kind: 'extend', fromId: 'c', toId: 'd' },
      { kind: 'extend', fromId: 'd', toId: 'e' },
    ],
    selected: ['a', 'c', 'd', 'e'],
    anchor: 'c',
  },
  {
    name: 'all from off',
    start: EMPTY_SELECTION,
    gestures: [{ kind: 'all' }],
    selected: ['a', 'b', 'c', 'd', 'e'],
    anchor: null,
  },
  {
    name: 'a second range replaces the first and keeps earlier rows',
    start: on({ selected: ['a', 'c'], anchor: 'c' }),
    gestures: [
      { kind: 'range', toId: 'e' },
      { kind: 'range', toId: 'd' },
    ],
    selected: ['a', 'c', 'd'],
    anchor: 'c',
  },
  {
    name: 'range with the anchor gone adds only its row',
    start: on({ selected: ['a', 'b'], anchor: 'gone' }),
    gestures: [{ kind: 'range', toId: 'd' }],
    selected: ['a', 'b', 'd'],
    anchor: 'd',
  },
  {
    name: 'toggle of the last row ends a click-started selection',
    start: on({ selected: ['a'], anchor: 'a', endsWhenEmpty: true }),
    gestures: [{ kind: 'toggle', id: 'a' }],
    selected: [],
    anchor: null,
    active: false,
  },
  {
    name: 'toggle of the last row keeps a menu-started selection',
    start: on({ selected: ['a'], anchor: 'a', endsWhenEmpty: false }),
    gestures: [{ kind: 'toggle', id: 'a' }],
    selected: [],
    anchor: 'a',
  },
  {
    name: 'drag selects the rows between, and gives them back',
    start: on({ selected: ['b'], anchor: 'b' }),
    gestures: [
      { kind: 'dragStart', id: 'a' },
      { kind: 'dragTo', id: 'd' },
      { kind: 'dragTo', id: 'c' },
    ],
    selected: ['a', 'b', 'c'],
    anchor: 'a',
  },
  {
    name: 'drag from a selected row removes rows',
    start: on({ selected: ['a', 'b', 'c'], anchor: 'c' }),
    gestures: [
      { kind: 'dragStart', id: 'a' },
      { kind: 'dragTo', id: 'b' },
    ],
    selected: ['c'],
    anchor: 'a',
  },
]

describe('applyGesture', () => {
  it.each(ROWS)('$name', ({ start, gestures, rows, selected, anchor, active }) => {
    const next = run(start, gestures, rows)
    expect([...next.selected].sort()).toEqual(selected)
    expect(next.anchor).toBe(anchor)
    expect(next.active).toBe(active ?? true)
  })

  it('marks a selection started by a gesture as ending when emptied', () => {
    expect(run(EMPTY_SELECTION, [{ kind: 'toggle', id: 'a' }]).endsWhenEmpty).toBe(true)
    expect(run(EMPTY_SELECTION, [{ kind: 'all' }]).endsWhenEmpty).toBe(true)
  })

  it('ignores a drag whose first row left the visible rows', () => {
    const dragging = run(on({ selected: [], anchor: null }), [
      { kind: 'dragStart', id: 'a' },
      { kind: 'dragTo', id: 'c' },
    ])
    const next = run(dragging, [{ kind: 'dragTo', id: 'd' }], {
      visibleIds: ['b', 'c', 'd', 'e'],
    })
    expect([...next.selected].sort()).toEqual(['b', 'c'])
    expect(next.anchor).toBeNull()
    expect(next.drag).toBeNull()
  })

  it('dragEnd clears the drag and keeps the selection', () => {
    const next = run(on({ selected: ['b'] }), [
      { kind: 'dragStart', id: 'a' },
      { kind: 'dragTo', id: 'c' },
      { kind: 'dragEnd' },
    ])
    expect(next.drag).toBeNull()
    expect([...next.selected].sort()).toEqual(['a', 'b', 'c'])
  })

  it('does not end a selection when a drag empties it', () => {
    const start = on({ selected: ['a'], anchor: 'a', endsWhenEmpty: true })
    const next = run(start, [{ kind: 'dragStart', id: 'a' }])
    expect(next.selected.size).toBe(0)
    expect(next.active).toBe(true)
  })

  it('does not end a selection when a prune empties it', () => {
    const start = on({ selected: ['a'], anchor: 'a', endsWhenEmpty: true })
    const next = run(start, [{ kind: 'dragEnd' }], { visibleIds: ['b', 'c'] })
    expect(next.selected.size).toBe(0)
    expect(next.active).toBe(true)
  })
})
