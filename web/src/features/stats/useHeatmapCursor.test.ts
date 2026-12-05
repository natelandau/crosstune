import { act, renderHook } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'
import {
  rowSteps,
  useHeatmapCursor,
  WEEK_COLUMN_STEPS,
  WEEK_ROW_STEPS,
  type HeatmapCursorOptions,
} from './useHeatmapCursor'

// Three weeks of cells; only the count matters, so no clock is involved.
const COUNT = 21
const LAST = COUNT - 1

function setup(options: HeatmapCursorOptions = {}) {
  return renderHook(() => useHeatmapCursor(COUNT, options)).result
}

describe('useHeatmapCursor', () => {
  it('lands on the last cell on the first arrow key, or on the cell asked for', () => {
    const result = setup()
    expect(result.current.chosen).toBeNull()
    act(() => void result.current.move('ArrowUp'))
    expect(result.current.chosen).toBe(LAST)
    const fromStart = setup({ first: 0 })
    act(() => void fromStart.current.move('ArrowDown'))
    expect(fromStart.current.chosen).toBe(0)
  })

  it.each([
    { layout: 'year grid', steps: WEEK_COLUMN_STEPS, left: 3, right: 17, up: 9, down: 11 },
    { layout: 'month calendars', steps: WEEK_ROW_STEPS, left: 9, right: 11, up: 3, down: 17 },
    { layout: 'hours of a day', steps: rowSteps(4), left: 9, right: 11, up: 6, down: 14 },
  ])('moves across the $layout from the middle cell', ({ steps, left, right, up, down }) => {
    for (const [key, expected] of [
      ['ArrowLeft', left],
      ['ArrowRight', right],
      ['ArrowUp', up],
      ['ArrowDown', down],
    ] as const) {
      const result = setup({ steps })
      act(() => result.current.choose(10))
      act(() => void result.current.move(key))
      expect(result.current.chosen).toBe(expected)
    }
  })

  it('clamps at both ends', () => {
    const result = setup()
    act(() => result.current.choose(2))
    act(() => void result.current.move('ArrowLeft'))
    expect(result.current.chosen).toBe(0)
    act(() => void result.current.move('ArrowUp'))
    expect(result.current.chosen).toBe(0)
    act(() => result.current.choose(LAST - 2))
    act(() => void result.current.move('ArrowRight'))
    expect(result.current.chosen).toBe(LAST)
    act(() => void result.current.move('ArrowDown'))
    expect(result.current.chosen).toBe(LAST)
  })

  it('jumps to the ends with Home and End', () => {
    const result = setup()
    act(() => void result.current.move('Home'))
    expect(result.current.chosen).toBe(0)
    act(() => void result.current.move('End'))
    expect(result.current.chosen).toBe(LAST)
  })

  it('says whether it handled a key', () => {
    const result = setup()
    let handled = true
    act(() => {
      handled = result.current.move('a')
    })
    expect(handled).toBe(false)
    expect(result.current.chosen).toBeNull()
  })

  it('moves from the index the caller keeps and reports each choice', () => {
    const onChoose = vi.fn()
    const result = setup({ steps: WEEK_ROW_STEPS, chosen: 10, onChoose })
    expect(result.current.chosen).toBe(10)
    act(() => void result.current.move('ArrowDown'))
    expect(onChoose).toHaveBeenCalledWith(17)
    act(() => result.current.choose(4))
    expect(onChoose).toHaveBeenLastCalledWith(4)
    // The caller's index wins until the caller changes it.
    expect(result.current.chosen).toBe(10)
  })
})
