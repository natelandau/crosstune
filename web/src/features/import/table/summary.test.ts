import { expect, it } from 'vitest'
import type { Instrument } from '../../../api/vocabulary'
import { chooseColumns, findHeaderRow, tunesFromTable } from './columns'
import { countTuneRows, summarizeTable, haveSameTunings } from './summary'

it.each([
  ['a number is no title', [['Tune', 'Key'], ['1. Lost Girl', 'A'], ['2.'], ['3.']]],
  ['a row with no title and a key', [['Tune', 'Key'], ['1.', 'A'], ['Lost Girl']]],
  [
    'a value that is not imported',
    [
      ['Tune', 'Stars'],
      ['Lost Girl', '5'],
      ['', '4'],
    ],
  ],
])('counts as many tunes as the import finds: %s', (_, rows) => {
  const headerRow = findHeaderRow(rows, false)
  const columns = chooseColumns(rows, new Set(), headerRow)
  const { rows: tuneRows } = summarizeTable(rows, headerRow, columns.length)
  const tunes = tunesFromTable(rows, columns, headerRow, { played: new Set(), date1904: false })
  expect(tunes.length).toBeGreaterThan(0)
  expect(countTuneRows(rows, tuneRows, columns)).toBe(tunes.length)
})

it.each<[string, string[], Instrument[], boolean]>([
  ['every instrument has every tuning', ['AEAE', 'GDGD'], ['violin', 'mandolin'], true],
  ['one value is no known tuning', ['AEAE', 'XYZ'], ['violin', 'mandolin'], false],
  ['no value is a known tuning', ['XYZ', 'weird'], ['violin', 'guitar'], false],
  ['one instrument lacks a tuning', ['AEAE'], ['violin', 'guitar'], false],
  ['there is one instrument', ['AEAE'], ['violin'], false],
])('instruments use the same tunings only when %s', (title, texts, instruments, expected) => {
  expect(haveSameTunings(texts, instruments), title).toBe(expected)
})
