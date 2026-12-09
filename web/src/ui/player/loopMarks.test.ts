import { describe, expect, it } from 'vitest'
import cases from '../../../../fixtures/player/loop-marks.json'
import { type LoopMark, type LoopMarksInput, loopMarks } from './loopMarks'

type Case = LoopMarksInput & { expect: LoopMark[] }

describe('loopMarks', () => {
  it.each((cases as Case[]).map((c, index) => ({ index, ...c })))(
    'case $index: $loops.length loops',
    ({ expect: expected, index: _index, ...input }) => {
      expect(loopMarks(input)).toEqual(expected)
    },
  )

  it.each((cases as Case[]).map((c, index) => ({ index, ...c })))(
    'case $index: marks and targets never overlap',
    ({ expect: _expected, index: _index, ...input }) => {
      const result = loopMarks(input)
      let markRight = 0
      let targetRight = 0
      for (const mark of result) {
        expect(mark.markLeftPx).toBeGreaterThanOrEqual(markRight)
        expect(mark.targetLeftPx).toBeGreaterThanOrEqual(targetRight)
        expect(mark.markWidthPx).toBeGreaterThanOrEqual(0)
        markRight = mark.markLeftPx + mark.markWidthPx
        targetRight = mark.targetLeftPx + mark.targetWidthPx
      }
    },
  )
})
