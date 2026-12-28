import { expect, it } from 'vitest'
import type { FoundData } from './importPages'
import { readPastedText } from './readPastedText'
import { textKey } from './textKey'

it.each([
  ['a Markdown table', '| Tune | Key |\n| --- | --- |\n| Lost Girl | A |', 'table'],
  ['spreadsheet cells', 'Tune\tKey\nLost Girl\tA', 'table'],
  ['a list', '- Lost Girl\n- Sally Ann', 'tunes'],
])('reads %s', async (_, text, kind) => {
  const found = await readPastedText(text)
  expect(found.kind).toBe(kind)
  // The same text is the same read, whenever it is read again.
  const readKeyOf = (one: FoundData) =>
    one.kind === 'table' ? one.table.readKey : one.kind === 'tunes' ? one.readKey : null
  expect(readKeyOf(found)).toBe(textKey(text))
})
