import { describe, expect, test } from 'vitest'
import { TUNE_LIMITS } from '../../../api/vocabulary'
import { foundTune } from '../foundTune'
import { buildRows, IMPORT_LIMIT } from './reviewModel'

describe('buildRows', () => {
  test('keeps the first tunes up to the limit and counts the rest', () => {
    const tunes = Array.from({ length: IMPORT_LIMIT + 2 }, (_, i) => foundTune(`Tune ${i}`))
    const { rows, dropped } = buildRows(tunes, 1)
    expect(rows.map((row) => row.tune.title)).toEqual(
      tunes.slice(0, IMPORT_LIMIT).map((tune) => tune.title),
    )
    expect(new Set(rows.map((row) => row.key)).size).toBe(IMPORT_LIMIT)
    expect(dropped).toBe(2)
  })

  test('keeps every tune that shares a title, each one checked', () => {
    const { rows } = buildRows([foundTune('Sally Ann'), foundTune('Sally Ann')], 1)
    expect(rows.map((row) => [row.tune.title, row.included])).toEqual([
      ['Sally Ann', true],
      ['Sally Ann', true],
    ])
  })

  // A character outside the basic plane is two UTF-16 units and one code point.
  test.each([
    ['at the limit', '\u{1d11e}'.repeat(TUNE_LIMITS.title), false],
    ['over the limit', '\u{1d11e}'.repeat(TUNE_LIMITS.title + 1), true],
  ])('cuts a title %s by code points', (_, title, shortened) => {
    const [row] = buildRows([foundTune(title)], 1).rows
    expect(row).toMatchObject({
      tune: { title: '\u{1d11e}'.repeat(TUNE_LIMITS.title) },
      shortened,
    })
  })
})
