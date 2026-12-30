import { expect, it } from 'vitest'
import type { FoundData } from './importPages'
import { readPastedText } from './readPastedText'

const readKeyOf = (found: FoundData) =>
  found.kind === 'table' ? found.table.readKey : found.kind === 'tunes' ? found.readKey : null

it.each([
  ['a Markdown table', '| Tune | Key |\n| --- | --- |\n| Lost Girl | A |', 'table'],
  ['spreadsheet cells', 'Tune\tKey\nLost Girl\tA', 'table'],
  ['a list', '- Lost Girl\n- Sally Ann', 'tunes'],
])('reads %s, and as the same text with other line ends', async (_, text, kind) => {
  const found = await readPastedText(text)
  expect(found.kind).toBe(kind)
  const readKey = readKeyOf(found)
  expect(readKey).toBeTruthy()
  expect(readKeyOf(await readPastedText(text.replaceAll('\n', '\r\n')))).toBe(readKey)
})
