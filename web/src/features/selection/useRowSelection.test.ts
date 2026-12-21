import { act, renderHook } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { useRowSelection } from './useRowSelection'

const IDS = ['a', 'b', 'c', 'd', 'e']

function setup(initial: { ids?: readonly string[]; active?: boolean } = {}) {
  const hook = renderHook(({ ids }) => useRowSelection(ids), {
    initialProps: { ids: initial.ids ?? IDS },
  })
  if (initial.active ?? true) act(() => hook.result.current.enter())
  return hook
}

describe('useRowSelection', () => {
  it('toggles a tune on and off', () => {
    const { result } = setup()
    act(() => result.current.toggle('b'))
    expect(result.current.isSelected('b')).toBe(true)
    expect(result.current.count).toBe(1)
    act(() => result.current.toggle('b'))
    expect(result.current.count).toBe(0)
  })

  it('selects all visible tunes and deselects them', () => {
    const { result } = setup()
    act(() => result.current.toggleAll())
    expect(result.current.count).toBe(5)
    expect(result.current.allSelected).toBe(true)
    act(() => result.current.toggleAll())
    expect(result.current.count).toBe(0)
    expect(result.current.allSelected).toBe(false)
  })

  it('is never all selected with nothing visible', () => {
    const { result } = setup({ ids: [] })
    expect(result.current.allSelected).toBe(false)
  })

  it('drops tunes that are no longer visible', () => {
    const { result, rerender } = setup()
    act(() => result.current.toggleAll())
    rerender({ ids: ['a', 'c'] })
    expect(result.current.count).toBe(2)
    expect(result.current.isSelected('b')).toBe(false)
    rerender({ ids: IDS })
    expect(result.current.isSelected('b')).toBe(false)
  })

  it('clears when selection mode ends', () => {
    const { result } = setup()
    act(() => result.current.toggle('a'))
    act(() => result.current.exit())
    expect(result.current.active).toBe(false)
    expect(result.current.count).toBe(0)
  })

  it('clears when selection mode ends while the visible tunes change', () => {
    const { result, rerender } = setup()
    act(() => result.current.toggleAll())
    rerender({ ids: ['a', 'c'] })
    act(() => result.current.exit())
    rerender({ ids: IDS })
    expect(result.current.count).toBe(0)
  })

  it('keeps a menu-started selection on when pruning empties it', () => {
    const { result, rerender } = setup({ active: false })
    act(() => result.current.enter('b'))
    rerender({ ids: ['a', 'c'] })
    expect(result.current.count).toBe(0)
    expect(result.current.active).toBe(true)
  })

  it('applies two gestures sent before a render', () => {
    const { result } = setup()
    act(() => {
      result.current.gesture({ kind: 'dragStart', id: 'a' })
      result.current.gesture({ kind: 'dragTo', id: 'c' })
    })
    expect([...result.current.selected].sort()).toEqual(['a', 'b', 'c'])
  })

  it('selectAll selects every visible tune', () => {
    const { result } = setup()
    act(() => result.current.selectAll())
    expect(result.current.count).toBe(5)
    expect(result.current.allSelected).toBe(true)
  })

  it('clear empties the selection and stays on', () => {
    const { result } = setup()
    act(() => result.current.toggle('b'))
    act(() => result.current.clear())
    expect(result.current.count).toBe(0)
    expect(result.current.active).toBe(true)
  })

  it('keeps its callbacks stable across renders that change nothing', () => {
    const { result, rerender } = setup()
    const first = result.current
    rerender({ ids: IDS })
    expect(result.current.isSelected).toBe(first.isSelected)
    expect(result.current.gesture).toBe(first.gesture)
    expect(result.current.toggleAll).toBe(first.toggleAll)
  })
})
