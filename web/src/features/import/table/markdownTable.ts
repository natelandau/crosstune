import type { FoundTune } from '../foundTune'
import { loadReader } from './loadReader'

export interface MarkdownTable {
  /** The rows of every table in the text, joined by their column names. */
  rows: string[][]
  /** The tunes of the lines outside the tables, which follow the tunes of the table. */
  otherTunes: FoundTune[]
}

const DIVIDER_CHARACTERS = /^[\s|:-]+$/

/** True for a line that can be the divider of a table. A line of only `-` never is. */
export function canBeDivider(line: string): boolean {
  return DIVIDER_CHARACTERS.test(line) && line.includes('-') && /[|:]/.test(line)
}

/** Load the Markdown parser. Throws a `ReaderLoadError` when it does not load. */
export const loadMarkdownReader = () => loadReader(() => import('./parseMarkdownTable'))

/**
 * Read the Markdown tables of a text as one table, or return null when it holds none. Only a text
 * that can hold a table waits for the Markdown parser to load. Throws a `ReaderLoadError` when
 * it does not load, and an `ImportReadError` for a text that is too large.
 */
export async function readMarkdownTable(text: string): Promise<MarkdownTable | null> {
  if (!text.match(/[^\r\n]+/g)?.some(canBeDivider)) return null
  const { parseMarkdownTable } = await loadMarkdownReader()
  return parseMarkdownTable(text)
}
