import { describe, expect, test } from 'vitest'
import type { FoundTune } from '../foundTune'
import { chooseColumns, countRowsBelowNames, findHeaderRow, tunesFromTable } from './columns'

function readTunes(rows: string[][]): FoundTune[] {
  const headerRow = findHeaderRow(rows, false)
  return tunesFromTable(rows, chooseColumns(rows, new Set(), headerRow), headerRow, {
    played: new Set(),
    date1904: false,
  })
}

describe('tunesFromTable', () => {
  // Ignoring case in Unicode would make each of these letters equal an ASCII one.
  test.each([
    ['Status', 'Learn\u0131ng'],
    ['Key', 'A \u017fharp'],
    ['Mode', 'm\u0131nor'],
    ['Learned On', '1 Augu\u017ft 2019'],
  ])('a letter outside ASCII never spells a value of %s', (name, value) => {
    const [tune] = readTunes([
      ['Tune', name],
      ['Lost Girl', value],
    ])
    expect(tune?.notImported).toEqual([`${name} ${value}`])
  })

  test('a word of the language never names a mode', () => {
    const [tune] = readTunes([
      ['Tune', 'Mode'],
      ['Lost Girl', 'constructor'],
    ])
    expect(tune).toMatchObject({ modes: [], notImported: ['Mode constructor'] })
  })

  test('a tune carries its row as it was written', () => {
    const [tune] = readTunes([
      ['Tune', 'Stars', 'Key'],
      ['1. **Lost Girl**', '5', 'G'],
    ])
    expect(tune?.source).toBe('1. **Lost Girl**\t5\tG')
  })
})

test.each([
  { table: 'with column names', names: [['Tune', 'Key']] },
  { table: 'with no column names', names: [] },
])('a table $table counts only its tunes', ({ names }) => {
  const rows = [...names, ['Lost Girl', 'G'], [], ['Lost John', 'A']]
  expect(countRowsBelowNames(rows, false)).toBe(2)
})

test('a tuning column that must be chosen lists the instruments with all of its tunings', () => {
  const rows = [
    ['Tune', 'Tuning'],
    ['Lost Girl', 'AEAE'],
    ['Lost John', 'GDAE'],
    ['Lost Boy', 'capo 2'],
  ]
  expect(chooseColumns(rows, new Set(), 0)[1]).toEqual({
    target: 'choose_instrument',
    fittingInstruments: ['violin', 'mandolin'],
  })
})
