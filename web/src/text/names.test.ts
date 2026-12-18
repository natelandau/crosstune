import { describe, expect, it } from 'vitest'
import { applyNameChange, nameListText, replaceName, splitNameText, tidyNames } from './names'

interface NameCase {
  description: string
  input: { op: 'tidy' | 'split' | 'text'; value: string | string[]; limit?: number }
  expected: { names?: string[]; text?: string | null }
}

// The API and the Apple app read the same files, so every client applies one name rule.
const files = import.meta.glob<NameCase>('../../../fixtures/names/*.json', {
  eager: true,
  import: 'default',
})
const cases = Object.entries(files).map(([path, value]) => [path.split('/').pop()!, value] as const)

describe('name fixtures', () => {
  it('finds the fixture files', () => {
    expect(cases.length).toBeGreaterThan(0)
  })

  it.each(cases)('%s', (_file, { input, expected }) => {
    if (input.op === 'tidy') expect(tidyNames(input.value as string[])).toEqual(expected.names)
    if (input.op === 'split') expect(splitNameText(input.value as string)).toEqual(expected.names)
    if (input.op === 'text') {
      expect(nameListText(input.value as string[], input.limit!)).toEqual(expected.text)
    }
  })
})

describe('splitNameText', () => {
  it.each([
    ['Ruth Adams, Ben and Ada', ['Ruth Adams', 'Ben', 'Ada']],
    [null, []],
    [undefined, []],
  ])('reads %j', (text, names) => {
    expect(splitNameText(text)).toEqual(names)
  })
})

describe('nameListText', () => {
  it.each([
    // 7 code points, 12 UTF-16 units.
    [['🎻🎻🎻', '🎻🎻', '🎻'], 7, '🎻🎻🎻, 🎻🎻'],
  ])('joins %j within %i', (names, limit, text) => {
    expect(nameListText(names, limit)).toBe(text)
  })
})

describe('applyNameChange', () => {
  it.each([
    {
      change: 'removes by same name, then appends and tidies',
      names: ['Ada', 'Ben'],
      remove: ['ADA'],
      add: ['Cy, Dee', 'ben'],
      result: ['Ben', 'Cy', 'Dee'],
    },
    {
      change: 'respells a removed name that an added one folds the same as, in place',
      names: ['tommy jarrell', 'Ben'],
      remove: ['tommy jarrell'],
      add: ['Tommy Jarrell', 'Cy'],
      result: ['Tommy Jarrell', 'Ben', 'Cy'],
    },
  ])('$change', ({ names, remove, add, result }) => {
    expect(applyNameChange(names, { remove, add })).toEqual(result)
  })
})

describe('replaceName', () => {
  it.each([
    [['Bruce', 'Rayna Gellert'], 'Bruce', 'Rayna Gellert', ['Rayna Gellert']],
    [['Ed Haley', 'Bruce'], 'Bruce', 'Bruce Molsky', ['Ed Haley', 'Bruce Molsky']],
    [['Rayna Gellert', 'rayna gellert'], 'Rayna Gellert', 'rayna gellert', ['rayna gellert']],
    [['Ada', 'Bruce', 'bruce'], 'BRUCE', 'Cy', ['Ada', 'Cy']],
  ])('%j, %s to %s', (names, from, to, expected) => {
    expect(replaceName(names, from, to)).toEqual(expected)
  })
})
