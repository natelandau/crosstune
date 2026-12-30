import { fromMarkdown } from 'mdast-util-from-markdown'
import { gfmTableFromMarkdown } from 'mdast-util-gfm-table'
import { gfmTable } from 'micromark-extension-gfm-table'
import { ImportReadError } from '../importReadError'
import { isWhitespace } from '../list/characters'
import {
  ListCounter,
  MOST_CELL_CHARACTERS,
  MOST_CELLS,
  refuseLongText,
  type CellCounter,
} from '../readLimits'
import { canBeDivider } from './markdownTable'

/** One table, and the lines it covers. */
export interface LineTable {
  firstLine: number
  lastLine: number
  /** The names, then the rows, each up to its last cell with text. */
  rows: string[][]
}

/** A text prepared for the parser. */
interface TableText {
  /**
   * An empty line stands between those with a `|` and those without, and each line with a `|`
   * starts with one.
   */
  lines: readonly string[]
  /** A character that is not in the text. */
  unused: string
}

// The parser takes thousands of times the memory of its text, so it gets a part at a time.
const CHARACTERS_AT_ONCE = 100_000

// Rows with more cells than the names keep them, so these fit the rows of any table.
const MADE_NAMES = ['|x', '|-']

// No table needs these, and some take the square of the text's length to parse.
const MARKS = [
  'attention',
  'autolink',
  'characterEscape',
  'characterReference',
  'codeText',
  'hardBreakEscape',
  'htmlText',
  'labelEnd',
  'labelStartImage',
  'labelStartLink',
]
const WITHOUT_MARKS = { disable: { null: MARKS } }
// Every line of a table starts with `|`, so none starts a list or a quote.
const WITHOUT_MARKS_AND_LISTS = { disable: { null: [...MARKS, 'blockQuote', 'list'] } }

/** Take the `|` that the parser counts as part of a cell off its ends. */
function cellText(source: string): string {
  const text = (source.startsWith('|') ? source.slice(1) : source).trimEnd()
  return (text.endsWith('|') ? text.slice(0, -1) : text).trim()
}

/** Cut the empty cells off the end of a row. */
function withoutEmptyEnd(row: string): string {
  let end = row.length
  while (end > 0 && (row[end - 1] === '|' || isWhitespace(row[end - 1]))) end -= 1
  return row.slice(0, end)
}

/**
 * Write each run of empty cells in a row as one cell with `mark` and its length, because the
 * parser is slow to build each one.
 */
function shortenEmptyCells(row: string, mark: string): string {
  // A line of one `|` is not a row.
  if (row === '') return '||'
  return row.replace(/\|(?:\s*\|){2,}/g, (cells) => `|${mark}${countPipes(cells) - 1}|`)
}

/** The cells of a shortened row, up to the last with text. */
function restoreEmptyCells(cells: readonly string[], mark: string): string[] {
  const restored: string[] = []
  for (const text of cells.slice(0, cells.findLastIndex((cell) => cell !== '') + 1)) {
    if (!text.startsWith(mark)) restored.push(text)
    else for (let left = Number(text.slice(1)); left > 0; left -= 1) restored.push('')
  }
  return restored
}

function parseTables(lines: readonly string[], mark: string): LineTable[] {
  const text = lines.join('\n')
  const { children } = fromMarkdown(text, {
    extensions: [gfmTable(), WITHOUT_MARKS_AND_LISTS],
    mdastExtensions: [gfmTableFromMarkdown()],
  })
  return children.flatMap((node): LineTable[] => {
    if (node.type !== 'table' || !node.position) return []
    const rows = node.children.map((row) =>
      restoreEmptyCells(
        row.children.map(({ position }) =>
          cellText(text.slice(position?.start.offset, position?.end.offset)),
        ),
        mark,
      ),
    )
    return [{ firstLine: node.position.start.line - 1, lastLine: node.position.end.line - 1, rows }]
  })
}

/** The end of the part that starts at a line: at least two lines, because names need a divider. */
function endOfPart(lines: readonly string[], start: number): number {
  let characters = 0
  let at = start
  while (at < lines.length && (at < start + 2 || characters < CHARACTERS_AT_ONCE)) {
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

/** The number of cells of a line that starts with `|`. */
function countCells(line: string): number {
  return countPipes(line) - (line.length > 1 && line.endsWith('|') ? 1 : 0)
}

const FILLED_CELL = /[^\s|][^|]*/g

/**
 * Read the table of a long run of lines that all start with `|`. No such line ends a table, so
 * each line after the divider is a row.
 */
function readLongRun(run: readonly string[], mark: string, counter: CellCounter): LineTable | null {
  let from = 0
  let to = endOfPart(run, from)
  let table = parseTables(run.slice(from, to), mark)[0]
  while (!table && to < run.length) {
    // The last line can be the names for a divider that comes next.
    from = to - 1
    to = endOfPart(run, from)
    table = parseTables(run.slice(from, to), mark)[0]
  }
  if (!table) return null

  const later = run.slice(to)
  // The first table keeps its columns. A later one can lose its empty cells when it is joined.
  const countRow = counter.isEmpty
    ? countPipes
    : (row: string) => row.match(FILLED_CELL)?.length ?? 0
  let cells = 0
  const shortened = later.map((line) => {
    const row = withoutEmptyEnd(line)
    if (row !== '') cells += countRow(row)
    counter.refuseMore(cells)
    return shortenEmptyCells(row, mark)
  })
  const { rows } = table
  for (let next = 0; next < shortened.length;) {
    const partEnd = endOfPart(shortened, next)
    const [part] = parseTables([...MADE_NAMES, ...shortened.slice(next, partEnd)], mark)
    for (const row of part?.rows.slice(1) ?? []) rows.push(row)
    next = partEnd
  }
  return { firstLine: from + table.firstLine, lastLine: run.length - 1, rows }
}

// Code between fences, and the kinds of HTML that go on past an empty line until they are closed.
const OPENS_LONG_BLOCK =
  /^(?:```|~~~|<(?:!--|\?|![a-z]|!\[CDATA\[|(?:script|pre|style|textarea)(?:\s|>|$)))/i

// A line that cannot open or close such a block.
const PLAIN_LINE = /^[\p{L}|][^<>`~]*$/u

// Lists and quotes this deep say no more than their first and last few, and the parser is slow with
// many. A `-` or `+` with no space after it is no marker: it can be part of a `-->`.
const MARKER = String.raw`(?:>[ \t]*|(?:[-+*]|\d{1,9}[.)])[ \t]+)`
const DEEP_MARKERS = new RegExp(`^(${MARKER})(${MARKER}{3,})(?=${MARKER}{4})`)

function shortenMarkers(line: string): string {
  return line.replace(
    DEEP_MARKERS,
    // A `>` can close HTML, so one stays.
    (_, first: string, middle: string) => first + (middle.includes('>') ? '>' : ''),
  )
}

// The parser takes the square of the number of lines in nested lists, so it gets a few at a time.
const BLOCK_CHARACTERS_AT_ONCE = 1_000
const QUOTE_MARKERS = /^(?:> ?)+/

type Block = ReturnType<typeof fromMarkdown>['children'][number]

interface LineRange {
  firstLine: number
  lastLine: number
}

/**
 * Find the innermost block that can go on after the end of a part, or null. `end` is the number of
 * lines in the part. After them comes one more line of plain text, in the quotes of the last line.
 */
function findOpenBlock(children: readonly Block[], end: number, isInQuote = false): Block | null {
  const last = children.at(-1)
  if (!last?.position) return null
  if (last.type === 'blockquote') return findOpenBlock(last.children, end, true)
  const before = children.at(-2)
  if (last.position.start.line <= end) return lastItem(last)
  // The text after a link definition goes on with it, so a tag there starts no HTML.
  if (last.type === 'paragraph' && before?.type === 'definition') {
    if (before.position?.end.line === end) return before
  }
  // A line in a quote can be indented, and then it goes on with the last item of a list before it.
  return isInQuote && before?.type === 'list' ? lastItem(before) : null
}

function lastItem(block: Block): Block {
  return block.type === 'list' ? (block.children.at(-1) ?? block) : block
}

/**
 * A line that opens the same kind of block again, short because every later part starts with it.
 * `end` is the number of lines in the part.
 */
function shortenOpening(line: string, { type, position }: Block, end: number): string {
  const start = (position?.start.column ?? 1) - 1
  // The quotes that hold the block. Only spaces can make this longer.
  const quote = line.slice(0, Math.min(start, 100))
  // The line can be a tag or an empty list on its own, and text after the line before it.
  if (type === 'paragraph') return `${quote}x`
  // Only an item that ends in a paragraph takes in the plain text after the part.
  if (type === 'listItem') return quote + ((position?.end.line ?? 0) > end ? '- x' : '- # x')
  if (line.length <= BLOCK_CHARACTERS_AT_ONCE) return line
  const text = line.slice(start, start + BLOCK_CHARACTERS_AT_ONCE)
  if (type === 'code') return quote + text
  // A tag cut short is no HTML. Any whole tag goes on to the next empty line.
  if (type === 'html') return quote + (OPENS_LONG_BLOCK.test(text) ? text : '<b>')
  return quote + (type === 'definition' ? '[a]: b' : 'x')
}

/** Find the blocks of code and HTML at the top level of a text. */
function findBlocks(lines: readonly string[]): LineRange[] {
  const blocks: LineRange[] = []
  // The first line of a block that is still open opens it again in the next part.
  let opening: { place: number; text: string } | null = null
  let next = 0
  while (next < lines.length) {
    const places: number[] = opening ? [opening.place] : []
    const part: string[] = opening ? [opening.text] : []
    let characters = 0
    // An empty line can end a block, so a part never ends with one.
    while (
      next < lines.length &&
      (characters < BLOCK_CHARACTERS_AT_ONCE || lines[next - 1] === '')
    ) {
      const line = lines[next] ?? ''
      characters += line.length + 1
      places.push(next)
      part.push(line)
      next += 1
    }
    if (next < lines.length) part.push(`${QUOTE_MARKERS.exec(part.at(-1) ?? '')?.[0] ?? ''}x`)
    const { children } = fromMarkdown(part.join('\n'), {
      extensions: [gfmTable(), WITHOUT_MARKS],
      mdastExtensions: [gfmTableFromMarkdown()],
    })
    for (const { type, position } of children) {
      if ((type !== 'code' && type !== 'html') || !position) continue
      const isCut = next < lines.length && position.end.line > places.length
      if (isCut) continue
      const firstLine = places[position.start.line - 1] ?? 0
      blocks.push({ firstLine, lastLine: (places[position.end.line] ?? next) - 1 })
    }
    const block = findOpenBlock(children, places.length)
    const start = (block?.position?.start.line ?? 1) - 1
    opening = block && {
      place: places[start] ?? 0,
      text: shortenOpening(part[start] ?? '', block, places.length),
    }
  }
  return blocks
}

/** The first and the last line of each block of code or HTML. A table inside is not a table. */
function findCodeAndHtml(lines: readonly string[]): LineRange[] {
  if (!lines.some((line) => OPENS_LONG_BLOCK.test(line))) return []
  // Repeated plain and empty lines say nothing more to the parser.
  const texts: string[] = []
  const places: number[] = []
  lines.forEach((line, place) => {
    const text = PLAIN_LINE.test(line) ? 'x' : shortenMarkers(line)
    const before = texts.at(-1)
    if ((text === 'x' || text === '') && text === before) return
    if (text === 'x' && before === '' && texts.at(-2) === 'x' && lines[place + 1] === '') return
    texts.push(text)
    places.push(place)
  })
  return findBlocks(texts).map(({ firstLine, lastLine }) => ({
    firstLine: places[firstLine] ?? 0,
    lastLine: (places[lastLine + 1] ?? lines.length) - 1,
  }))
}

/**
 * Find the tables that are not inside a list, a quote, code, or HTML. Each table is read when it
 * is asked for, so a reader that stops early saves the work.
 *
 * @throws ImportReadError when a table, or the text beside it, is too large.
 */
export function* findMarkdownTables(
  { lines, unused }: TableText,
  counter: CellCounter,
): Generator<LineTable> {
  const canStartTable = (names: number) => {
    const divider = lines[names + 1] ?? ''
    const text = lines[names] ?? ''
    return text.includes('|') && canBeDivider(divider) && countCells(text) === countCells(divider)
  }
  let nameCells = 0
  lines.forEach((line, place) => {
    if (canStartTable(place)) nameCells += countCells(line)
  })
  if (nameCells === 0) return
  // The parser is slow to build even the empty names, which the counter leaves out.
  if (nameCells > MOST_CELLS) throw new ImportReadError('text', 'too_large')

  // The rest of the text is a list, whose limit saves the parser from a very long one.
  new ListCounter().addLines(lines.filter((line) => line !== '' && !line.includes('|')).length)
  for (const line of lines) {
    if (line.length <= MOST_CELL_CHARACTERS) continue
    for (const cell of line.split('|')) refuseLongText(cell.trim(), 'text')
  }

  // Runs that hold no table need no parser, so several short ones with a table share one call.
  let waiting: { text: string; place: number }[] = []
  let characters = 0
  function* readWaiting(): Generator<LineTable> {
    const read = waiting
    waiting = []
    characters = 0
    if (read.length === 0) return
    for (const table of parseTables(
      read.map(({ text }) => text),
      unused,
    )) {
      const firstLine = read[table.firstLine]?.place ?? 0
      yield { ...table, firstLine, lastLine: firstLine + table.lastLine - table.firstLine }
    }
  }

  const blocks = findCodeAndHtml(lines)
  let nextBlock = 0
  let place = 0
  while (place < lines.length) {
    const block = blocks[nextBlock]
    if (block && place >= block.firstLine) {
      place = Math.max(place, block.lastLine + 1)
      nextBlock += 1
      continue
    }
    if (!canStartTable(place)) {
      place += 1
      continue
    }

    const start = place
    const emptyLine = lines.indexOf('', start)
    const end = emptyLine < 0 ? lines.length : emptyLine
    place = end
    const run = lines.slice(start, end)
    const length = run.reduce((sum, line) => sum + line.length, 0)
    if (length > CHARACTERS_AT_ONCE) {
      yield* readWaiting()
      const table = readLongRun(run, unused, counter)
      if (table) {
        yield {
          ...table,
          firstLine: start + table.firstLine,
          lastLine: start + table.lastLine,
        }
      }
      continue
    }
    run.forEach((line, index) => {
      // The names and the divider of a table must keep the same number of cells.
      const isRow = !canBeDivider(line) && !canBeDivider(run[index + 1] ?? '')
      waiting.push({
        text: isRow ? shortenEmptyCells(withoutEmptyEnd(line), unused) : line,
        place: start + index,
      })
    })
    waiting.push({ text: '', place: end })
    characters += length
    if (characters > CHARACTERS_AT_ONCE) yield* readWaiting()
  }
  yield* readWaiting()
}
