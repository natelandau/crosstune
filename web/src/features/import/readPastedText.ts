import { isBlankTable } from './blankTable'
import type { FoundData } from './importPages'
import { needsAI } from './needsAI'
import { readList } from './readList'
import { readMarkdownTable } from './table/markdownTable'
import { parseDelimited } from './table/parseDelimited'

/**
 * Read a pasted text or a text file: as a Markdown table, then as the cells of a spreadsheet, and
 * then as a list. Only a list can need AI.
 *
 * @throws ImportReadError when the text holds too much.
 * @throws ReaderLoadError when the code that reads a Markdown table does not load.
 */
export async function readPastedText(text: string): Promise<FoundData> {
  const markdown = await readMarkdownTable(text)
  if (markdown && !(isBlankTable(markdown.rows) && markdown.otherTunes.length === 0)) {
    return { kind: 'table', table: { ...markdown, fromMarkdown: true, date1904: false } }
  }
  const rows = parseDelimited(text, 'paste')
  if (rows && !isBlankTable(rows)) {
    return { kind: 'table', table: { rows, fromMarkdown: false, date1904: false, otherTunes: [] } }
  }
  const read = readList(text)
  return { kind: 'tunes', tunes: read.tunes, needsAI: needsAI(text, read) }
}
