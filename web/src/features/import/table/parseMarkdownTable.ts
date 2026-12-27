import type { FoundTune } from '../foundTune'
import { appendAll } from '../list/appendAll'
import { readList } from '../readList'
import { CellCounter, ListCounter } from '../readLimits'
import { findMarkdownTables } from './findMarkdownTables'
import { JoinedTable } from './joinedTable'
import type { MarkdownTable } from './markdownTable'

/** A text that the parser reads as people mean it, and where each of its lines comes from. */
interface PreparedText {
  lines: string[]
  /** The place of each prepared line in the pasted text, or null for an added empty line. */
  sources: (number | null)[]
  /** The character that stands for a `|` that is part of a cell. */
  pipe: string
  /** A second character that is not in the text. */
  unused: string
}

const FENCE = /^(?:`{3,}|~{3,})\s*[^\s`~]*$/
// One blank line does what many do, and a long run of them would take much memory.
const BLANK_LINES = /(?:\r\n|\r(?!\n)|\n)\s*[\r\n]/g
const FIRST_PRIVATE_CHARACTER = 0xe000

function unusedCharacter(text: string, from: number): string {
  const used = new Set(text)
  let code = from
  while (used.has(String.fromCodePoint(code))) code += 1
  return String.fromCodePoint(code)
}

/**
 * Change what stops the standard from finding a table that a person can see: indents, code
 * fences, and text directly beside the table or before its first `|`.
 */
function prepareText(pasted: readonly string[]): PreparedText {
  const text = pasted.join('\n')
  const pipe = unusedCharacter(text, FIRST_PRIVATE_CHARACTER)
  const unused = unusedCharacter(text, (pipe.codePointAt(0) ?? 0) + 1)
  const lines: string[] = []
  const sources: (number | null)[] = []
  let hadPipe = false
  pasted.forEach((source, index) => {
    const trimmed = source.trim()
    if (trimmed === '|' || FENCE.test(trimmed)) return
    const line = trimmed.replaceAll('\\|', pipe)
    const hasPipe = line.includes('|')
    if (lines.length > 0 && hasPipe !== hadPipe) {
      lines.push('')
      sources.push(null)
    }
    lines.push(hasPipe && !line.startsWith('|') ? `|${line}` : line)
    sources.push(index)
    hadPipe = hasPipe
  })
  return { lines, sources, pipe, unused }
}

/**
 * Read the Markdown tables of a text as one table, or return null when it holds none.
 *
 * @throws ImportReadError when the table, or a line outside it, is too large.
 */
export function parseMarkdownTable(text: string): MarkdownTable | null {
  const pasted = text.replace(BLANK_LINES, '\n\n').split(/\r\n|\r|\n/)
  const prepared = prepareText(pasted)
  const counter = new CellCounter('text')
  const listCounter = new ListCounter()
  const joined = new JoinedTable(counter)
  const otherTunes: FoundTune[] = []
  const readOutside = (start: number, end: number) => {
    const lines = prepared.sources
      .slice(start, end)
      .flatMap((source) => (source === null ? [] : (pasted[source] ?? [])))
    appendAll(otherTunes, readList(lines.join('\n'), listCounter).tunes)
  }

  let next = 0
  for (const { firstLine, lastLine, rows } of findMarkdownTables(prepared, counter)) {
    readOutside(next, firstLine)
    joined.add(rows.map((row) => row.map((cell) => cell.replaceAll(prepared.pipe, '|'))))
    next = lastLine + 1
  }
  if (joined.rows.length === 0) return null
  readOutside(next, prepared.sources.length)
  return { rows: joined.rows, otherTunes }
}
