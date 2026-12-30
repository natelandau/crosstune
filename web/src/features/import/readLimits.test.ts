import { expect, it } from 'vitest'
import { ImportReadError } from './importReadError'
import {
  ListCounter,
  MOST_CELL_CHARACTERS,
  MOST_CELLS,
  MOST_CHARACTERS,
  MOST_LIST_ITEMS,
} from './readLimits'
import { readList } from './readList'
import { readMarkdownTable } from './table/markdownTable'
import { parseDelimited } from './table/parseDelimited'

type Reader = (text: string) => unknown

const file: Reader = (text) => parseDelimited(text, 'file')
const paste: Reader = (text) => parseDelimited(text, 'paste')
/** Read the end of a list that already has all the lines and tunes it may have but one. */
const readEndOfList = (text: string) => {
  const counter = new ListCounter()
  counter.addLines(MOST_LIST_ITEMS - 1)
  counter.addTunes(MOST_LIST_ITEMS - 1)
  return readList(text, counter)
}
const longText = 'a'.repeat(MOST_CELL_CHARACTERS)
const wideRow = `a${','.repeat(MOST_CELLS / 10 - 1)}b\n`
// In quotes, because the parser finds the end of a quoted cell much faster.
const longRow = `"${longText}"\n`
const rowsOfLongText = MOST_CHARACTERS / MOST_CELL_CHARACTERS
const NAMES = '|Tune|Key|\n|--|--|\n'
/** Two small tables. Joined, each row of the second gets an empty cell for each name of the first. */
const wideJoinedTables = [
  `|Tune${Array.from({ length: 1_000 }, (_, index) => `|n${index}`).join('')}|`,
  '|--'.repeat(1_001),
  '',
  `|Tune|Key|\n|--|--|\n${'|a|b|\n'.repeat(1_000)}`,
].join('\n')

it.each<[string, Reader, string]>([
  ['cells in a file', file, `${wideRow.repeat(10)}a,b`],
  ['cells in pasted cells', paste, `${wideRow.repeat(10)}a,b`.replaceAll(',', '\t')],
  ['cells in joined Markdown tables', readMarkdownTable, wideJoinedTables],
  ['text in a file', file, longRow.repeat(rowsOfLongText + 1)],
  ['text in one cell of a file', file, `${longText}a,b`],
  ['text in one pasted cell', paste, `${longText}a\tb`],
  ['text in one Markdown cell', readMarkdownTable, `${NAMES}|${longText}a|b|`],
  // The parser takes minutes for this cell, so its length must be checked first.
  ['marks in one Markdown cell', readMarkdownTable, `${NAMES}|${'*a'.repeat(100_000)}|b|`],
  ['text in a line of a list', readList, `${longText}a`],
  // Headings, so the lines give no tunes.
  ['lines in a list', readEndOfList, 'Key of D\nKey of G'],
  ['tunes in a list', readEndOfList, 'a / b'],
  [
    'lines beside Markdown tables',
    readMarkdownTable,
    `${'a\n'.repeat(MOST_LIST_ITEMS / 2)}${NAMES}|a|b|\n${'a\n'.repeat(MOST_LIST_ITEMS / 2 + 1)}`,
  ],
])('refuses too much: %s', async (_, read, text) => {
  // In a function, because some readers throw at once and others later. A result is left out,
  // because a failure would print all of it.
  const error: unknown = await (async () => read(text))().then(
    () => 'read the text',
    (reason: unknown) => reason,
  )
  expect(error).toBeInstanceOf(ImportReadError)
  expect(error).toMatchObject({ source: 'text', reason: 'too_large' })
})

it.each<[string, Reader, string, unknown]>([
  ['empty cells after the last', file, `a,b${','.repeat(MOST_CELLS)}`, [['a', 'b']]],
  ['blank lines at the end', file, `a,b${'\n'.repeat(MOST_CELLS + 1)}`, [['a', 'b']]],
  ['a long cell in a text that is a list', paste, `a\t${longText}a\nb\nc\nd`, null],
])('does not count %s', (_, read, text, expected) => {
  expect(read(text)).toEqual(expected)
})

it('reads as many cells as the limit allows', () => {
  expect(file(wideRow.repeat(10))).toHaveLength(10)
})

it('reads as many characters as the limit allows', () => {
  expect(file(longRow.repeat(rowsOfLongText))).toHaveLength(rowsOfLongText)
})

it.each<[string, Reader, string, unknown]>([
  ['a file', file, `${longText},b`, [[longText, 'b']]],
  ['pasted cells', paste, `${longText}\tb`, [[longText, 'b']]],
  [
    'a Markdown table',
    readMarkdownTable,
    `${NAMES}|${longText}|b|`,
    {
      rows: [
        ['Tune', 'Key'],
        [longText, 'b'],
      ],
      otherTunes: [],
    },
  ],
  ['a list', (text) => readList(text).tunes.length, longText, 1],
  ['the last line of a long list', (text) => readEndOfList(text).tunes.length, 'a', 1],
])(
  'reads a cell or a list of the most that the limit allows: %s',
  async (_, read, text, expected) => {
    expect(await read(text)).toEqual(expected)
  },
)

it('keeps the place of a value after a long run of empty Markdown cells', async () => {
  const empty = '|'.repeat(1_000)
  const read = await readMarkdownTable(`${NAMES}|a|b|\n${empty}c|\n${empty}`)
  const row = Array.from({ length: 1_000 }, (__, column) => (column === 999 ? 'c' : ''))
  expect(read?.rows.slice(1)).toEqual([['a', 'b'], row, []])
})
