import { isBlankTable } from './blankTable'
import type { FoundData, FoundTable } from './importPages'
import { readerOfList } from './importReport'
import { needsAI } from './needsAI'
import { readList } from './readList'
import { readMarkdownTable } from './table/markdownTable'
import { readRows } from './table/cells'
import { parseDelimited } from './table/parseDelimited'
import { textKey } from './textKey'

/** Give a table to its page with its cells already read, while the person sees that a read runs. */
export function tableFound(table: FoundTable): FoundData {
  readRows(table.rows)
  return { kind: 'table', table }
}

/**
 * Read a pasted text or a text file: as a Markdown table, then as the cells of a spreadsheet, and
 * then as a list. Only a list can need AI.
 *
 * @throws ImportReadError when the text holds too much.
 * @throws ReaderLoadError when the code that reads a Markdown table does not load.
 */
export async function readPastedText(text: string): Promise<FoundData> {
  const readKey = textKey(text)
  const markdown = await readMarkdownTable(text)
  if (markdown && !(isBlankTable(markdown.rows) && markdown.otherTunes.length === 0)) {
    return tableFound({ ...markdown, readKey, fromMarkdown: true, date1904: false })
  }
  const rows = parseDelimited(text, 'paste')
  if (rows && !isBlankTable(rows)) {
    return tableFound({ rows, readKey, fromMarkdown: false, date1904: false, otherTunes: [] })
  }
  const read = readList(text)
  return {
    kind: 'tunes',
    tunes: read.tunes,
    reader: readerOfList(read.tunes),
    readKey,
    textForAI: needsAI(text, read) ? text : undefined,
  }
}
