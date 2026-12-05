import { describe, expect, it } from 'vitest'
import { keyRanking } from './keyRanking'
import type { KeyRow } from './types'

describe('keyRanking', () => {
  it('counts a key’s tunes with no mode in a row named by the key alone', () => {
    // 5 tunes in D: 2 with no mode, 2 D major, 1 D mixolydian. 1 tune in A, dorian.
    const rows: KeyRow[] = [
      {
        key: 'D',
        count: 5,
        modes: [
          { value: 'major', count: 2 },
          { value: 'mixolydian', count: 1 },
        ],
      },
      { key: 'A', count: 1, modes: [{ value: 'dorian', count: 1 }] },
      { key: 'G', count: 3, modes: [] },
    ]
    const ranked = keyRanking(rows)
    expect(ranked.map(({ name, count }) => [name, count])).toEqual([
      ['G', 3],
      ['D', 2],
      ['D major', 2],
      ['D mixolydian', 1],
      ['A dorian', 1],
    ])
    expect(ranked.find((row) => row.name === 'D')).toMatchObject({ key: 'D', mode: null })
    expect(ranked.find((row) => row.name === 'D major')).toMatchObject({ key: 'D', mode: 'major' })
    const tunesWithKey = rows.reduce((sum, row) => sum + row.count, 0)
    expect(ranked.reduce((sum, row) => sum + row.count, 0)).toBe(tunesWithKey)
  })
})
