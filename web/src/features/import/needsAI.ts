import { wholeKey } from './list/keys'
import { cutIntoPieces } from './list/linePieces'
import { listLines, readListLine, withoutAddresses } from './list/listLine'
import { wholeTuning } from './list/tunings'
import { lowerAscii } from './list/characters'
import type { ListRead } from './readList'

const LONG_LINE_CHARACTERS = 80
const TITLES_IN_A_ROW = 3
// More than one line in this many must be hard to read.
const LINES_FOR_EACH_HARD_LINE = 5
// Many lines that give one tune are a list in a shape the rules cannot split.
const LONG_LIST_LINES = 20

const LETTER = /\p{L}/u
const ARTICLES: ReadonlySet<string> = new Set(['the', 'a', 'an'])

function isTitle(text: string): boolean {
  return (
    LETTER.test(text) &&
    !ARTICLES.has(lowerAscii(text)) &&
    !wholeKey(text) &&
    wholeTuning(text) === null
  )
}

function holdsTitlesInARow(text: string): boolean {
  const titles = text.split(',').filter((part) => isTitle(part.trim()))
  return titles.length >= TITLES_IN_A_ROW
}

/**
 * True when a line can be long or hold titles in a row once it is read. A read never makes a line
 * longer or adds a comma, so any other line needs none, which saves time on a long list.
 */
function canBeHardToRead(source: string): boolean {
  return source.length > LONG_LINE_CHARACTERS || source.split(',').length >= TITLES_IN_A_ROW
}

/** True when the rules cannot read the list well, so AI reads it better. */
export function needsAI(text: string, read: ListRead): boolean {
  if (read.lineCount > LONG_LIST_LINES && read.tunes.length === 1) return true

  let longLines = 0
  let linesOfTitles = 0
  for (const source of listLines(text)) {
    if (!canBeHardToRead(source)) continue
    const line = readListLine(source)
    if (Array.from(line.text).length > LONG_LINE_CHARACTERS) longLines += 1
    const pieces = cutIntoPieces(line.characters)
    if (pieces.some((piece) => holdsTitlesInARow(withoutAddresses(piece)))) linesOfTitles += 1
  }
  return Math.max(longLines, linesOfTitles) * LINES_FOR_EACH_HARD_LINE > read.lineCount
}
