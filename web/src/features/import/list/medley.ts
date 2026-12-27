import { appendAll } from './appendAll'
import { hasLetterOrNumber, isWhitespaceOrSeparator } from './characters'
import { isEndingInBrackets, isOnlyEndings } from './endings'
import { plainCharacters, type LineCharacter } from './lineCharacters'
import { trimCharacters, withoutAddresses } from './listLine'

const PART_SEPARATOR = ' / '

// Far more than a key, a tuning, and brackets around addresses need. Brackets with more in them are
// never read, so deeply nested ones stay fast.
const MAX_CHARACTERS_OF_ENDING = 100

interface BracketPair {
  start: number
  end: number
}

/** What brackets hold when their addresses are taken out. */
type BracketContent = 'empty' | 'ending' | 'words'

/** The pairs of `(...)` and `[...]`, by the index of their opening bracket. */
function findBracketPairs(piece: readonly LineCharacter[]): Map<number, BracketPair> {
  const pairs = new Map<number, BracketPair>()
  const openParentheses: number[] = []
  const openBrackets: number[] = []
  piece.forEach(({ character }, end) => {
    if (character === '(') openParentheses.push(end)
    if (character === '[') openBrackets.push(end)
    if (character !== ')' && character !== ']') return
    const start = (character === ')' ? openParentheses : openBrackets).pop()
    if (start !== undefined) pairs.set(start, { start, end })
  })
  return pairs
}

/** For each index, how many characters before it are no address, whitespace, or separator. */
function countWrittenCharacters(piece: readonly LineCharacter[]): number[] {
  const counts = [0]
  let count = 0
  for (const { address, character } of piece) {
    if (address === null && !isWhitespaceOrSeparator(character)) count += 1
    counts.push(count)
  }
  return counts
}

function readBracketContent(
  piece: readonly LineCharacter[],
  { start, end }: BracketPair,
  writtenBefore: readonly number[],
): BracketContent {
  const written = (writtenBefore[end] ?? 0) - (writtenBefore[start + 1] ?? 0)
  if (written > MAX_CHARACTERS_OF_ENDING) return 'words'
  const text = withoutAddresses(piece.slice(start + 1, end))
  if (text === '') return 'empty'
  return isEndingInBrackets(text) ? 'ending' : 'words'
}

/** Split a piece on " / ", but not inside an ending in brackets, such as `(A / AEAE)`. */
function splitOnSlashes(piece: readonly LineCharacter[]): LineCharacter[][] {
  const separator = plainCharacters(PART_SEPARATOR)
  const isSeparatorAt = (index: number) =>
    separator.every(({ character }, offset) => piece[index + offset]?.character === character)

  const pairs = findBracketPairs(piece)
  const writtenBefore = countWrittenCharacters(piece)
  // Each pair is read once, so a long medley in brackets stays fast.
  const readPairs = new Map<BracketPair, BracketContent>()
  const contentOf = (pair: BracketPair): BracketContent => {
    const known = readPairs.get(pair)
    if (known) return known
    const content = readBracketContent(piece, pair, writtenBefore)
    readPairs.set(pair, content)
    return content
  }
  const around: BracketPair[] = []
  const isInEnding = (index: number) => {
    while ((around.at(-1)?.end ?? index) < index) around.pop()
    // Brackets with only addresses in them are taken out too, so the pair around them counts.
    const nearest = around.findLast((pair) => pair.end > index && contentOf(pair) !== 'empty')
    return nearest !== undefined && contentOf(nearest) === 'ending'
  }

  const parts: LineCharacter[][] = []
  let start = 0
  for (let index = 0; index < piece.length; index += 1) {
    const pair = pairs.get(index)
    if (pair) around.push(pair)
    if (!isSeparatorAt(index) || isInEnding(index)) continue
    parts.push(piece.slice(start, index))
    start = index + separator.length
    index = start - 1
  }
  parts.push(piece.slice(start))
  return parts.map(trimCharacters).filter((part) => part.length > 0)
}

/** Split a medley into its tunes. A part that is only a key or a tuning joins the tune beside it. */
export function splitMedley(piece: readonly LineCharacter[]): LineCharacter[][] {
  const separator = plainCharacters(PART_SEPARATOR)
  const parts: LineCharacter[][] = []
  let last: LineCharacter[] | undefined
  // Endings with no tune before them wait here for the first tune.
  let next: LineCharacter[] = []
  for (const part of splitOnSlashes(piece)) {
    const text = withoutAddresses(part)
    if (!hasLetterOrNumber(text) && part.some(({ address }) => address !== null)) {
      parts.push(part)
      continue
    }
    const isTune = !isOnlyEndings(text)
    const target = isTune || !last ? next : last
    if (target.length > 0) appendAll(target, separator)
    appendAll(target, part)
    if (isTune) {
      parts.push(next)
      last = next
      next = []
    }
  }
  if (next.length > 0) parts.push(next)
  return parts
}
