import { hasLetterOrNumber, isWhitespace, isWordCharacter, lowerAscii } from './characters'
import { addressCharacter, type LineCharacter, type LineLink } from './lineCharacters'
import { isMarker } from './markers'

/** Texts that say what a link leads to, and so never name a tune. */
const LABELS = [
  'Apple Music',
  'Bandcamp',
  'Internet Archive',
  'Slippery-Hill',
  'Slippery Hill',
  'SoundCloud',
  'Spotify',
  'TIDAL',
  'YouTube Music',
  'YouTube',
  'ABC',
  'audio',
  'here',
  'links',
  'link',
  'listen',
  'MP3',
  'notation',
  'PDF',
  'recordings',
  'recording',
  'sheet music',
  'source',
  'tabs',
  'tab',
  'videos',
  'video',
]

const LABEL_PATTERN = `(?:${LABELS.map((label) => label.replace(' ', '\\s+')).join('|')})`
// With no `u` flag, `i` never matches a letter outside ASCII to one inside it.
const ONLY_LABELS = new RegExp(`^${LABEL_PATTERN}(?:\\s+${LABEL_PATTERN})*$`, 'i')

const ENDS_ADDRESS: ReadonlySet<string> = new Set('<>"|')
const DROPPED_FROM_ADDRESS_END: ReadonlySet<string> = new Set(".,;:!?'*~`")
const SCHEMES = ['http://', 'https://']

interface MarkdownLinkSpan {
  /** From the `[` to after the closing `)`. */
  start: number
  end: number
  textEnd: number
  url: string
}

/** The length of the `http://` or `https://` at `index`, or 0. */
function schemeLength(characters: readonly string[], index: number): number {
  if (characters[index] !== 'h' && characters[index] !== 'H') return 0
  const start = lowerAscii(characters.slice(index, index + 'https://'.length).join(''))
  return SCHEMES.find((scheme) => start.startsWith(scheme))?.length ?? 0
}

function skipWhitespace(characters: readonly string[], from: number): number {
  let index = from
  while (isWhitespace(characters[index])) index += 1
  return index
}

/** Where a Markdown address can end, found in one pass so many unclosed links stay fast. */
interface AddressLimits {
  /** For each `(`, the index of the `)` that closes it. */
  closingParentheses: ReadonlyMap<number, number>
  /** For each index, the first whitespace at or after it, or the line's end. */
  nextWhitespace: readonly number[]
}

function findAddressLimits(characters: readonly string[]): AddressLimits {
  const closingParentheses = new Map<number, number>()
  const openParentheses: number[] = []
  characters.forEach((character, index) => {
    if (character === '(') openParentheses.push(index)
    if (character !== ')') return
    const open = openParentheses.pop()
    if (open !== undefined) closingParentheses.set(open, index)
  })

  const nextWhitespace = Array.from(characters, () => characters.length)
  for (let index = characters.length - 1; index >= 0; index -= 1) {
    nextWhitespace[index] = isWhitespace(characters[index])
      ? index
      : (nextWhitespace[index + 1] ?? characters.length)
  }
  return { closingParentheses, nextWhitespace }
}

/** Read `(address "title")` from the `(` at `open`. */
function readMarkdownAddress(
  characters: readonly string[],
  open: number,
  limits: AddressLimits,
): { url: string; end: number } | null {
  const start = skipWhitespace(characters, open + 1)
  const scheme = schemeLength(characters, start)
  if (scheme === 0) return null

  const end = Math.min(
    limits.closingParentheses.get(open) ?? characters.length,
    limits.nextWhitespace[start] ?? characters.length,
  )
  if (end <= start + scheme) return null

  let index = skipWhitespace(characters, end)
  const quote = characters[index]
  if (quote === '"' || quote === "'") {
    const closingQuote = characters.indexOf(quote, index + 1)
    if (closingQuote < 0) return null
    index = skipWhitespace(characters, closingQuote + 1)
  }
  if (characters[index] !== ')') return null
  return { url: characters.slice(start, end).join(''), end: index + 1 }
}

function findMarkdownLinks(characters: readonly string[]): MarkdownLinkSpan[] {
  const limits = findAddressLimits(characters)
  const links: MarkdownLinkSpan[] = []
  const openBrackets: number[] = []
  let index = 0
  while (index < characters.length) {
    if (characters[index] === '[') openBrackets.push(index)
    if (characters[index] === ']') {
      const start = openBrackets.pop()
      const holdsLink = start !== undefined && start < (links.at(-1)?.start ?? -1)
      if (start !== undefined && !holdsLink && characters[index + 1] === '(') {
        const address = readMarkdownAddress(characters, index + 1, limits)
        if (address) {
          links.push({ start, textEnd: index, ...address })
          index = address.end
          continue
        }
      }
    }
    index += 1
  }
  return links
}

/** For each index, true when it holds a `)` or `]` that an earlier bracket opens. */
function pairedClosingBrackets(characters: readonly string[]): boolean[] {
  let parentheses = 0
  let brackets = 0
  return characters.map((character) => {
    if (character === '(') parentheses += 1
    if (character === '[') brackets += 1
    if (character === ')' && parentheses > 0) {
      parentheses -= 1
      return true
    }
    if (character === ']' && brackets > 0) {
      brackets -= 1
      return true
    }
    return false
  })
}

/** The end of the address that starts at `from`, or `from` when none does. */
function endOfAddress(characters: readonly string[], from: number, limit: number): number {
  const scheme = schemeLength(characters, from)
  if (scheme === 0) return from
  let end = from
  while (end < limit) {
    const character = characters[end] ?? ''
    if (isWhitespace(character) || ENDS_ADDRESS.has(character)) break
    end += 1
  }

  const paired = pairedClosingBrackets(characters.slice(from, end))
  const isDropped = (index: number) => {
    const character = characters[index] ?? ''
    if (character === ')' || character === ']') return !paired[index - from]
    return DROPPED_FROM_ADDRESS_END.has(character)
  }
  while (end > from + scheme && isDropped(end - 1)) end -= 1
  return end > from + scheme ? end : from
}

/** The characters from `from` to `to`, with each bare address as one character. */
function readBareAddresses(
  characters: readonly string[],
  from: number,
  to: number,
  markdownLink: LineLink | null,
): LineCharacter[] {
  const read: LineCharacter[] = []
  let index = from
  while (index < to) {
    const canStart = !isWordCharacter(characters[index - 1])
    const end = canStart ? endOfAddress(characters, index, to) : index
    if (end > index) {
      const url = characters.slice(index, end).join('')
      read.push(addressCharacter({ url, isLabel: false }, markdownLink))
      index = end
    } else {
      read.push({ character: characters[index] ?? '', address: null, markdownLink })
      index += 1
    }
  }
  return read
}

/** True when the text says only what a link leads to, or nothing, and so is no tune's title. */
export function isLabelText(text: string): boolean {
  if (!hasLetterOrNumber(text) || isMarker(text.trim())) return true
  const characters = Array.from(text)
  const start = characters.findIndex(hasLetterOrNumber)
  const end = characters.findLastIndex(hasLetterOrNumber)
  return ONLY_LABELS.test(characters.slice(start, end + 1).join(''))
}

/**
 * Read a line with each web address as one character. A Markdown link becomes its text, or its
 * address alone when the text is only a label.
 */
export function readLinks(line: string): LineCharacter[] {
  const characters = Array.from(line)
  const read: LineCharacter[] = []
  const append = (added: readonly LineCharacter[]) => {
    for (const character of added) read.push(character)
  }

  let index = 0
  for (const { start, end, textEnd, url } of findMarkdownLinks(characters)) {
    const isImage = start > index && characters[start - 1] === '!'
    append(readBareAddresses(characters, index, isImage ? start - 1 : start, null))

    const link: LineLink = { url, isLabel: false }
    const text = readBareAddresses(characters, start + 1, textEnd, link)
    const words = text.map(({ character, address }) => (address ? ' ' : character)).join('')
    if (isLabelText(words)) append([addressCharacter({ url, isLabel: true })])
    else append(text)
    index = end
  }
  append(readBareAddresses(characters, index, characters.length, null))
  return read
}
