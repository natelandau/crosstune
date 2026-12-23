import { describe, expect, it } from 'vitest'
import { LOOP_MS, PLUCKS, STRING_COUNT, stringVibration } from './stringVibration'

const strings = Array.from({ length: STRING_COUNT }, (_, string) => string)

describe('stringVibration', () => {
  it('sounds the plucked string loudest at each pluck', () => {
    for (const { atMs, string } of PLUCKS) {
      const levels = strings.map((each) => stringVibration(each, atMs).level)
      expect(levels.indexOf(Math.max(...levels))).toBe(string)
    }
  })

  it('continues the same rhythm in a page loaded any number of loops later', () => {
    for (const string of strings) {
      const early = stringVibration(string, 700)
      const late = stringVibration(string, 700 + 1000 * LOOP_MS)
      expect(late.level).toBeCloseTo(early.level)
      expect(late.bend).toBeCloseTo(early.bend)
    }
  })
})
