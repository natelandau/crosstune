import { fromMarkdown } from 'mdast-util-from-markdown'
import { gfmTableFromMarkdown } from 'mdast-util-gfm-table'
import { gfmTable } from 'micromark-extension-gfm-table'
import { ImportReadError } from '../importReadError'
import { isWhitespace } from '../list/characters'
import { MOST_CELLS, refuseLongText, type CellCounter } from '../readLimits'
import { canBeDivider } from './markdownTable'

/** One table, and the lines it covers. */
export interface LineTable {
  firstLine: number
  lastLine: number
  /** The names, then the rows, each up to its last cell with text. */
  rows: string[][]
}

// The parser takes thousands of times the memory of its text, so it gets a part at a time.
const CHARACTERS_AT_ONCE = 100_000

// Rows with more cells than the names keep them, so these fit the rows of any table.
const MADE_NAMES = ['|x', '|-']

/** Take the `|` that the parser counts as part of a cell off its ends. */
function cellText(source: string): string {
  const text = (source.startsWith('|') ? source.slice(1) : source).trimEnd()
  return (text.endsWith('|') ? text.slice(0, -1) : text).trim()
}

function withoutEmptyEnd(row: string[]): string[] {
  return row.slice(0, row.findLastIndex((text) => text !== '') + 1)
}

function parse(text: string) {
  return fromMarkdown(text, {
    extensions: [gfmTable()],
    mdastExtensions: [gfmTableFromMarkdown()],
  }).children
}

function parseTables(lines: readonly string[]): LineTable[] {
  const text = lines.join('\n')
  return parse(text).flatMap((node): LineTable[] => {
    if (node.type !== 'table' || !node.position) return []
    const firstLine = node.position.start.line - 1
    if (!lines[firstLine]?.includes('|')) return []
    const rows = node.children.map((row) =>
      withoutEmptyEnd(
        row.children.map(({ position }) => {
          const cell = cellText(text.slice(position?.start.offset, position?.end.offset))
          refuseLongText(cell, 'text')
          return cell
        }),
      ),
    )
    return [{ firstLine, lastLine: node.position.end.line - 1, rows }]
  })
}

/** The end of the part that starts at a line: at least two lines, because names need a divider. */
function endOfPart(lines: readonly string[], start: number, end: number): number {
  let characters = 0
  let at = start
  while (at < end && (at < start + 2 || characters < CHARACTERS_AT_ONCE)) {
    characters += lines[at]?.length ?? 0
    at += 1
  }
  return at
}

function countPipes(line: string): number {
  let count = 0
  for (let at = line.indexOf('|'); at >= 0; at = line.indexOf('|', at + 1)) count += 1
  return count
}

/** Cut the empty cells off the end of a row, because the parser is slow to build each one. */
function withoutEmptyCells(line: string): string {
  let end = line.length
  while (end > 0 && (line[end - 1] === '|' || isWhitespace(line[end - 1]))) end -= 1
  // A line of one `|` is not a row.
  return end === 0 ? '||' : line.slice(0, end)
}

const FILLED_CELL = /[^\s|][^|]*/g

/**
 * Read the table of a long run of lines that all start with `|`. No such line ends a table, so
 * each line after the divider is a row.
 */
function readLongRun(
  lines: readonly string[],
  start: number,
  end: number,
  counter: CellCounter,
): LineTable | null {
  // Only the names and the divider of a table can be read here, so this many cells have no use.
  if (lines.slice(start, end).some((line) => countPipes(line) > MOST_CELLS)) {
    throw new ImportReadError('text', 'too_large')
  }
  let from = start
  let to = endOfPart(lines, from, end)
  let table = parseTables(lines.slice(from, to))[0]
  while (!table && to < end) {
    // The last line can be the names for a divider that comes next.
    from = to - 1
    to = endOfPart(lines, from, end)
    table = parseTables(lines.slice(from, to))[0]
  }
  if (!table) return null

  const firstLine = from + table.firstLine
  const later = lines.slice(to, end).map(withoutEmptyCells)
  // The first table keeps its columns. A later one can lose its empty cells when it is joined.
  const countCells = counter.isEmpty
    ? countPipes
    : (line: string) => line.match(FILLED_CELL)?.length ?? 0
  let cells = 0
  for (const line of later) {
    if (line !== '||') cells += countCells(line)
    counter.refuseMore(cells)
  }
  const { rows } = table
  for (let next = 0; next < later.length;) {
    const partEnd = endOfPart(later, next, later.length)
    const part = parseTables([...MADE_NAMES, ...later.slice(next, partEnd)])[0]
    for (const row of part?.rows.slice(1) ?? []) rows.push(row)
    next = partEnd
  }
  return { firstLine, lastLine: end - 1, rows }
}

// Code between fences, and the kinds of HTML that go on past an empty line until they are closed.
const OPENS_LONG_BLOCK =
  /^(?:```|~~~|<(?:!--|\?|![a-z]|!\[CDATA\[|(?:script|pre|style|textarea)(?:\s|>|$)))/i

/**
 * Find where the code or HTML that a run leaves open ends, or the end of the run when it leaves
 * none open. A table inside is not a table.
 */
function endOfLongBlock(lines: readonly string[], start: number, end: number): number {
  // Tables take the most time to parse and cannot close the block. An open block takes the
  // added last line in, and a closed one leaves it as a paragraph.
  const parseFrom = (from: number, to: number) =>
    parse(
      [...lines.slice(from, to).map((line) => (canBeDivider(line) ? 'x' : line)), '', 'x'].join(
        '\n',
      ),
    )

  const last = parseFrom(start, end).at(-1)
  if (last?.type !== 'html' && last?.type !== 'code') return end
  const from = start + (last.position?.start.line ?? 1) - 1
  let to = end
  while (to < lines.length) {
    to = Math.min(lines.length, to + (to - from) + 1)
    const [block, next] = parseFrom(from, to)
    if (next) return from + (block?.position?.end.line ?? 0)
  }
  return lines.length
}

/** The end of the run of lines with text that a line is in or before. */
function endOfRun(lines: readonly string[], from: number): number {
  const end = lines.indexOf('', from)
  return end < 0 ? lines.length : end
}

/**
 * Find the tables in lines where an empty line stands between those with a `|` and those without,
 * and each line with a `|` starts with one. Tables inside a list or a quote are left out. Each
 * table is read when it is asked for, so a reader that stops early saves the work.
 *
 * @throws ImportReadError when a table is too large.
 */
export function* findMarkdownTables(
  lines: readonly string[],
  counter: CellCounter,
): Generator<LineTable> {
  // Runs that hold no table need no parser, so several short ones with a table share one call.
  let waiting: number[] = []
  let characters = 0
  function* readWaiting(): Generator<LineTable> {
    const places = waiting
    waiting = []
    characters = 0
    if (places.length === 0) return
    for (const table of parseTables(places.map((place) => lines[place] ?? ''))) {
      const firstLine = places[table.firstLine] ?? 0
      yield { ...table, firstLine, lastLine: firstLine + table.lastLine - table.firstLine }
    }
  }

  let start = 0
  while (start < lines.length) {
    if (lines[start] === '') {
      start += 1
      continue
    }
    const end = endOfRun(lines, start)
    const run = lines.slice(start, end)
    if (!run[0]?.includes('|')) {
      if (run.some((line) => OPENS_LONG_BLOCK.test(line))) {
        start = endOfLongBlock(lines, start, end)
        continue
      }
    } else if (run.some(canBeDivider)) {
      const length = run.reduce((sum, line) => sum + line.length, 0)
      if (length > CHARACTERS_AT_ONCE) {
        yield* readWaiting()
        const table = readLongRun(lines, start, end, counter)
        if (table) yield table
      } else {
        for (let place = start; place <= end; place += 1) waiting.push(place)
        characters += length
        if (characters > CHARACTERS_AT_ONCE) yield* readWaiting()
      }
    }
    start = end + 1
  }
  yield* readWaiting()
}
