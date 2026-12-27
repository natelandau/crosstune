import { describe, expect, test } from 'vitest'
import cases from '../../../../../fixtures/import/delimited.json'
import { parseDelimited, type DelimitedSource } from './parseDelimited'

interface DelimitedCase {
  name: string
  from: DelimitedSource
  text: string
  expected: string[][] | null
}

describe('parseDelimited', () => {
  // The Swift client reads the same file, so both clients cut every text the same way.
  test.each(cases as DelimitedCase[])('$name', ({ text, from, expected }) => {
    expect(parseDelimited(text, from)).toEqual(expected)
  })
})
