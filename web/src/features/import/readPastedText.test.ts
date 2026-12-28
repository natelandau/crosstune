import { expect, it } from 'vitest'
import { readPastedText } from './readPastedText'

it.each([
  ['a Markdown table', '| Tune | Key |\n| --- | --- |\n| Lost Girl | A |', 'table'],
  ['spreadsheet cells', 'Tune\tKey\nLost Girl\tA', 'table'],
  ['a list', '- Lost Girl\n- Sally Ann', 'tunes'],
])('reads %s', async (_, text, kind) => {
  expect((await readPastedText(text)).kind).toBe(kind)
})
