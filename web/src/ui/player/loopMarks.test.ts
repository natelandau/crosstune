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
})
