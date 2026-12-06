import { describe, expect, it } from 'vitest'
import { movePlayhead, playheadShare, stillPlayhead } from './practicePlayhead'

const SWEEP_MS = 1000
const LOOP = { start: 0.5, end: 0.75 }

describe('the drawn playhead', () => {
  it.each([
    { name: 'wraps at the end of the waveform', loop: null, from: 0.9, afterMs: 200, at: 0.1 },
    { name: 'repeats inside its loop', loop: LOOP, from: 0.7, afterMs: 100, at: 0.55 },
    {
      name: 'jumps to the start of a loop it is outside',
      loop: LOOP,
      from: 0.2,
      afterMs: 0,
      at: 0.5,
    },
  ])('$name', ({ loop, from, afterMs, at }) => {
    const playhead = movePlayhead(stillPlayhead(from), {
      nowMs: 1000,
      speedPercent: 100,
      sweepMs: SWEEP_MS,
      loop,
    })
    expect(playheadShare(playhead, 1000 + afterMs)).toBeCloseTo(at)
  })

  it('keeps its place and changes its pace when the speed changes', () => {
    const moving = movePlayhead(stillPlayhead(0), {
      nowMs: 0,
      speedPercent: 100,
      sweepMs: SWEEP_MS,
      loop: null,
    })
    const slowed = movePlayhead(moving, {
      nowMs: 200,
      speedPercent: 50,
      sweepMs: SWEEP_MS,
      loop: null,
    })
    expect(playheadShare(slowed, 200)).toBeCloseTo(0.2)
    expect(playheadShare(slowed, 400)).toBeCloseTo(0.3)
  })
})
