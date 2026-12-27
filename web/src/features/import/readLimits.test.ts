import { expect, it } from 'vitest'
import { ImportReadError } from './importReadError'
import { MOST_CELL_CHARACTERS, MOST_CELLS, MOST_CHARACTERS } from './readLimits'
import { readList } from './readList'
import { readMarkdownTable } from './table/markdownTable'
import { parseDelimited } from './table/parseDelimited'

type Reader = (text: string) => unknown

const file: Reader = (text) => parseDelimited(text, 'file')
const paste: Reader = (text) => parseDelimited(text, 'paste')
const longText = 'a'.repeat(MOST_CELL_CHARACTERS)
const wideRow = `a${','.repeat(MOST_CELLS / 10 - 1)}b\n`
const rowsOfLongText = MOST_CHARACTERS / MOST_CELL_CHARACTERS
const NAMES = '|Tune|Key|\n|--|--|\n'
/** Tables whose names differ, so each adds a column to the joined table. */
const manyTables = (count: number) =>
  Array.from({ length: count }, (_, index) => `|Tune|n${index}|\n|--|--|\n|a|b|`).join('\n\n')

it.each<[string, Reader, string]>([
  ['cells in a file', file, `${wideRow.repeat(10)}a,b`],
  ['cells in pasted cells', paste, `${wideRow.repeat(10)}a,b`.replaceAll(',', '\t')],
  ['cells in joined Markdown tables', readMarkdownTable, manyTables(2_000)],
  ['text in a file', file, `${longText}\n`.repeat(rowsOfLongText + 1)],
  ['text in one cell of a file', file, `${longText}a,b`],
  ['text in one pasted cell', paste, `${longText}a\tb`],
  ['text in one Markdown cell', readMarkdownTable, `${NAMES}|${longText}a|b|`],
  ['text in a line of a list', readList, `${longText}a`],
])('refuses too much: %s', async (_, read, text) => {
  // In a function, because some readers throw at once and others later.
  const error: unknown = await (async () => read(text))().catch((reason: unknown) => reason)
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
