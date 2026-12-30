import { describe, expect, test } from 'vitest'
import cases from '../../../../../fixtures/import/delimited.json'
import { replaceUnstorableCharacters } from '../replaceUnstorableCharacters'
import { parseDelimited, type DelimitedSource } from './parseDelimited'

interface DelimitedCase {
  name: string
  from: DelimitedSource
  text: string
  expected: string[][] | null
}

/** Leave out what a reader never stores: empty cells that end a row, and empty rows that end a text. */
function withoutEmptyEnds(rows: string[][]): string[][] {
  const cut = rows.map((row) => row.slice(0, row.findLastIndex((cell) => cell !== '') + 1))
  return cut.slice(0, cut.findLastIndex((row) => row.length > 0) + 1)
}

describe('parseDelimited', () => {
  // The Swift client reads the same file, so both clients cut every text the same way.
  test.each(cases as DelimitedCase[])('$name', ({ text, from, expected }) => {
    expect(parseDelimited(replaceUnstorableCharacters(text), from)).toEqual(
      expected && withoutEmptyEnds(expected),
    )
  })
})
