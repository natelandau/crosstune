import { describe, expect, test } from 'vitest'
import cases from '../../../../fixtures/import/needs-ai.json'
import { needsAI } from './needsAI'
import { readList } from './readList'

describe('needsAI', () => {
  // The Swift client reads the same file, so both clients send the same lists to AI.
  test.each(cases)('$name', (c) => {
    expect(needsAI(c.input, readList(c.input))).toBe(c.needsAI)
  })
})
