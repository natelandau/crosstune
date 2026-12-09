import { describe, expect, it } from 'vitest'
import {
  BAR_GAP,
  BAR_WIDTH,
  barCount,
  createLevels,
  eachBar,
  MIN_BAR,
  pushLevel,
  rmsLevel,
  type Bar,
} from './waveformBars'

const STEP = BAR_WIDTH + BAR_GAP

/** The bars `eachBar` visits, in order. */
function layout(state: ReturnType<typeof createLevels>, width: number, height: number): Bar[] {
  const bars: Bar[] = []
  eachBar(state.levels, width, height, (x, y, w, h) => bars.push({ x, y, width: w, height: h }))
  return bars
}

describe('waveform bars', () => {
  it('reads silence as zero and a full-scale square wave as one', () => {
    expect(rmsLevel(new Uint8Array([128, 128, 128]))).toBe(0)
    expect(rmsLevel(new Uint8Array([0, 0]))).toBe(1)
    expect(rmsLevel(new Uint8Array([]))).toBe(0)
  })

  it('fits one bar per step across the width', () => {
    expect(barCount(10 * STEP)).toBe(10)
    expect(barCount(0)).toBe(0)
  })

  it('scrolls the newest level in at the right edge and drops the oldest', () => {
    const state = createLevels('scrolling')
    for (const level of [0.1, 0.2, 0.3]) pushLevel(state, level, 2)
    expect(state.levels).toEqual([0.2, 0.3])
    const bars = layout(state, 10 * STEP, 100)
    expect(bars.map((b) => b.x)).toEqual([8 * STEP, 9 * STEP])
  })

  it('draws only the newest levels that fit, the last at the right edge', () => {
    const levels = [0.1, 0.2, 0.3, 0.4, 0.5]
    const bars: number[] = []
    eachBar(levels, 2 * STEP, 100, (x) => bars.push(x))
    expect(bars).toEqual([0, STEP])
  })

  it('under fixed mode writes each level in place and cycles the slot without moving bars', () => {
    const state = createLevels('fixed')
    for (const level of [0.1, 0.2, 0.3]) pushLevel(state, level, 2)
    expect(state.levels).toEqual([0.3, 0.2])
    expect(state.cursor).toBe(1)
    const before = layout(state, 2 * STEP, 100).map((b) => b.x)
    pushLevel(state, 0.4, 2)
    expect(layout(state, 2 * STEP, 100).map((b) => b.x)).toEqual(before)
  })

  it('keeps fixed slots that still fit when the bar count changes', () => {
    const state = createLevels('fixed')
    for (const level of [0.1, 0.2, 0.3]) pushLevel(state, level, 3)
    pushLevel(state, 0.9, 2)
    expect(state.levels).toEqual([0.9, 0.2])
    expect(state.cursor).toBe(1)
  })

  it('clamps bar height between a visible minimum and the canvas, centered vertically', () => {
    const state = createLevels('scrolling')
    pushLevel(state, 0, 3)
    pushLevel(state, 1, 3)
    const [quiet, loud] = layout(state, 100, 40)
    expect(quiet).toMatchObject({ height: MIN_BAR, y: (40 - MIN_BAR) / 2 })
    expect(loud).toMatchObject({ height: 40, y: 0 })
  })
})
