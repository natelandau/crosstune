import { fromMarkdown } from 'mdast-util-from-markdown'
import { gfmTableFromMarkdown } from 'mdast-util-gfm-table'
import { gfmTable } from 'micromark-extension-gfm-table'
import type { FoundTune } from '../foundTune'
import { appendAll } from '../list/appendAll'
import { readList } from '../readList'
import { JoinedTable } from './joinedTable'
import type { MarkdownTable } from './markdownTable'

/** A text that the parser reads as people mean it, and where each of its lines comes from. */
interface PreparedText {
  text: string
  /** The place of each prepared line in the pasted text, or null for an added empty line. */
  sources: (number | null)[]
  /** The character that stands for a `|` that is part of a cell. */
  pipe: string
}

/** One table, and the prepared lines it covers. */
interface ParsedTable {
  firstLine: number
  lastLine: number
  rows: string[][]
}

const FENCE = /^(?:`{3,}|~{3,})\s*[^\s`~]*$/
const FIRST_PRIVATE_CHARACTER = 0xe000

function unusedCharacter(text: string): string {
  const used = new Set(text)
  let code = FIRST_PRIVATE_CHARACTER
  while (used.has(String.fromCodePoint(code))) code += 1
  return String.fromCodePoint(code)
}

/**
 * Change what stops the standard from finding a table that a person can see: indents, code
 * fences, and text directly beside the table or before its first `|`.
 */
function prepareText(pasted: readonly string[]): PreparedText {
  const pipe = unusedCharacter(pasted.join('\n'))
  const lines: string[] = []
  const sources: (number | null)[] = []
  let hadPipe = false
  pasted.forEach((source, index) => {
    const trimmed = source.trim().replaceAll('\0', '\uFFFD')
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
  return { text: lines.join('\n'), sources, pipe }
}

/** Take the `|` that the parser counts as part of a cell off its ends. */
function cellText(source: string): string {
  const text = (source.startsWith('|') ? source.slice(1) : source).trimEnd()
  return (text.endsWith('|') ? text.slice(0, -1) : text).trim()
}

/** Find the tables that are not inside a list or a quote. */
function findTables({ text, pipe }: PreparedText): ParsedTable[] {
  const { children } = fromMarkdown(text, {
    extensions: [gfmTable()],
    mdastExtensions: [gfmTableFromMarkdown()],
  })
  return children.flatMap((node) => {
    if (node.type !== 'table' || !node.position) return []
    const rows = node.children.map((row) =>
      row.children.map(({ position }) =>
        cellText(text.slice(position?.start.offset, position?.end.offset)).replaceAll(pipe, '|'),
      ),
    )
    const { start, end } = node.position
    return [{ firstLine: start.line - 1, lastLine: end.line - 1, rows }]
  })
}

/** Read the Markdown tables of a text as one table, or return null when it holds none. */
export function parseMarkdownTable(text: string): MarkdownTable | null {
  const pasted = text.split(/\r\n|\r|\n/)
  const prepared = prepareText(pasted)
  const tables = findTables(prepared)
  if (tables.length === 0) return null

  const joined = new JoinedTable()
  const otherTunes: FoundTune[] = []
  const readOutside = (start: number, end: number) => {
    const lines = prepared.sources
      .slice(start, end)
      .flatMap((source) => (source === null ? [] : (pasted[source] ?? [])))
    appendAll(otherTunes, readList(lines.join('\n')).tunes)
  }

  let next = 0
  for (const { firstLine, lastLine, rows } of tables) {
    readOutside(next, firstLine)
    joined.add(rows)
    next = lastLine + 1
  }
  readOutside(next, prepared.sources.length)
  return { rows: joined.rows, otherTunes }
}
