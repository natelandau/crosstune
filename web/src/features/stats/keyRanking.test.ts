import { describe, expect, it } from 'vitest'
import { keyRanking } from './keyRanking'
import type { KeyRow } from './types'

// 5 tunes in D: 2 D major, 1 D mixolydian, 1 D other, 1 with no mode.
const D: KeyRow = {
  key: 'D',
  count: 5,
  modes: [
    { value: 'major', count: 2 },
    { value: 'mixolydian', count: 1 },
    { value: 'other', count: 1 },
  ],
}

const count = (name: string) => keyRanking([D]).find((row) => row.name === name)?.count

describe('keyRanking', () => {
  it.each([
    { rule: 'a key row counts every tune in the key', name: 'D', expected: 5 },
    { rule: 'a mode row counts that mode’s tunes', name: 'D major', expected: 2 },
    { rule: 'mode other gives no row', name: 'D other', expected: undefined },
  ])('$rule', ({ name, expected }) => {
    expect(count(name)).toBe(expected)
  })

  it('names the key row by the key alone, with no mode, and ranks rows by count', () => {
    const ranked = keyRanking([D, { key: 'G', count: 3, modes: [] }])
    expect(ranked.map(({ name, mode }) => [name, mode])).toEqual([
      ['D', null],
      ['G', null],
      ['D major', 'major'],
      ['D mixolydian', 'mixolydian'],
    ])
  })
})
