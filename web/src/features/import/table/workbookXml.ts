import { ImportReadError } from '../importReadError'

function decodeXml(bytes: Uint8Array): string {
  const encoding =
    bytes[0] === 0xff && bytes[1] === 0xfe
      ? 'utf-16le'
      : bytes[0] === 0xfe && bytes[1] === 0xff
        ? 'utf-16be'
        : 'utf-8'
  try {
    return new TextDecoder(encoding, { fatal: true }).decode(bytes)
  } catch (error) {
    // The decoder throws this, and only this, for bytes that are not text.
    if (error instanceof TypeError) throw new ImportReadError('workbook', 'not_a_workbook')
    throw error
  }
}

const COMMENT = '<!--'
const CDATA = '<![CDATA['
const NOT_A_TAG = /<!--|<!\[CDATA\[|<\?(?!xml[\s?])/g

// Escaping makes a text up to five times as long.
const MOST_CDATA_CHARACTERS = 10_000_000

/** The part of an XML text that a comment, a CDATA section, or an instruction takes up. */
interface Section {
  contentStart: number
  contentEnd: number
  end: number
}

function sectionAt(text: string, start: number, opening: string): Section {
  const closing = opening === COMMENT ? '-->' : opening === CDATA ? ']]>' : '?>'
  const contentStart = start + opening.length
  const contentEnd = text.indexOf(closing, contentStart)
  if (contentEnd < 0) throw new ImportReadError('workbook', 'not_a_workbook')
  return { contentStart, contentEnd, end: contentEnd + closing.length }
}

function escapeText(text: string): string {
  return text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;')
}

/**
 * Rewrite the end of a text where it would join with the text after it: XML does not allow `]]>` in
 * text, and a parser reads `\r\n` as one line break.
 */
function closeEnd(text: string): string {
  if (text.endsWith(']')) return `${text.slice(0, -1)}&#93;`
  let end = text.length
  while (text[end - 1] === '\r') end -= 1
  // XML allows no reference outside the root element, so these are plain line breaks.
  return text.slice(0, end) + '\n'.repeat(text.length - end)
}

/**
 * Leave out the comments and the instructions, and write each CDATA section as ordinary text,
 * because Safari hangs on many of them. The text of every element stays the same, and each `<` that
 * is left starts a tag.
 */
function withoutComments(text: string): string {
  const kept: string[] = []
  let from = 0
  let isInTag = false
  let isInReference = false
  let cdataCharacters = 0
  NOT_A_TAG.lastIndex = 0
  for (let match = NOT_A_TAG.exec(text); match; match = NOT_A_TAG.exec(text)) {
    const [opening] = match
    const { contentStart, contentEnd, end } = sectionAt(text, match.index, opening)
    const before = text.slice(from, match.index)
    if (/[<>]/.test(before)) isInTag = before.lastIndexOf('<') > before.lastIndexOf('>')
    if (/[&;]/.test(before)) isInReference = before.lastIndexOf('&') > before.lastIndexOf(';')
    // XML allows none of the three inside a tag or a reference. The halves around it could join into
    // something new, such as another comment. A `>` in an attribute hides the rest of its tag from
    // this check, but no opening holds a `>`, so no halves around one can join.
    if (isInTag || isInReference) throw new ImportReadError('workbook', 'not_a_workbook')
    kept.push(closeEnd(before))
    if (opening === CDATA) {
      cdataCharacters += contentEnd - contentStart
      if (cdataCharacters > MOST_CDATA_CHARACTERS) {
        throw new ImportReadError('workbook', 'too_large')
      }
      kept.push(closeEnd(escapeText(text.slice(contentStart, contentEnd))))
    }
    from = end
    NOT_A_TAG.lastIndex = end
  }
  kept.push(text.slice(from))
  return kept.join('')
}

// Safari takes the square of this number to parse an element. Excel writes fewer than 100.
const MOST_ATTRIBUTES = 256
const SHORTEST_ATTRIBUTE = ' a=""'.length

// Safari looks through every namespace in scope for each name, and nested elements add theirs. Some
// programs write one or two on every element, so only an element with more counts.
const MOST_NAMESPACES = 1_000
const USUAL_NAMESPACES_OF_ELEMENT = 2

// Every element and attribute compares or copies the whole name of its namespace.
const LONGEST_NAMESPACE = 255

const TAG_NAME = /<[^\s<>/]+/y
const ATTRIBUTE = /\s+([^\s=<>"'/]+)\s*=\s*("[^"]*"|'[^']*')/y
const NAMESPACE = /\sxmlns[\s:=]/g
const NAMESPACE_NAME = /^xmlns(?::|$)/
const REFERENCE = /&[^&;]*;/g

interface Attribute {
  name: string
  /** As written, with its references. */
  value: string
}

/** The attributes of a start tag, up to one more than the limit. */
function readAttributes(xml: string, tagStart: number): Attribute[] {
  TAG_NAME.lastIndex = tagStart
  if (!TAG_NAME.test(xml)) return []
  ATTRIBUTE.lastIndex = TAG_NAME.lastIndex
  const attributes: Attribute[] = []
  while (attributes.length <= MOST_ATTRIBUTES) {
    const [, name, quoted] = ATTRIBUTE.exec(xml) ?? []
    if (name === undefined || quoted === undefined) break
    attributes.push({ name, value: quoted.slice(1, -1) })
  }
  return attributes
}

function refuseManyAttributes(xml: string): void {
  let start = xml.indexOf('<')
  while (start >= 0) {
    const next = xml.indexOf('<', start + 1)
    const length = (next < 0 ? xml.length : next) - start
    if (
      length > MOST_ATTRIBUTES * SHORTEST_ATTRIBUTE &&
      readAttributes(xml, start).length > MOST_ATTRIBUTES
    ) {
      throw new ImportReadError('workbook', 'too_large')
    }
    start = next
  }
}

function refuseHarmfulNamespaces(xml: string): void {
  let total = 0
  NAMESPACE.lastIndex = 0
  for (;;) {
    const match = NAMESPACE.exec(xml)
    if (!match) return
    const namespaces = readAttributes(xml, xml.lastIndexOf('<', match.index)).filter(({ name }) =>
      NAMESPACE_NAME.test(name),
    )
    total += Math.max(0, namespaces.length - USUAL_NAMESPACES_OF_ELEMENT)
    const isTooLong = namespaces.some(
      ({ value }) => value.replace(REFERENCE, 'x').length > LONGEST_NAMESPACE,
    )
    if (isTooLong || total > MOST_NAMESPACES) throw new ImportReadError('workbook', 'too_large')
    // The text after the tag can hold the same words, so go on at the next tag.
    const next = xml.indexOf('<', match.index)
    if (next < 0) return
    NAMESPACE.lastIndex = next
  }
}

/**
 * Parse a part of a workbook, and return its root element. `check` can refuse its text before
 * it is parsed.
 */
export function parseXml(bytes: Uint8Array, check?: (xml: string) => void): Element {
  const text = decodeXml(bytes)
  // An entity in a DOCTYPE can unpack to more than the memory holds.
  if (text.includes('<!DOCTYPE')) throw new ImportReadError('workbook', 'not_a_workbook')
  const xml = withoutComments(text)
  refuseManyAttributes(xml)
  refuseHarmfulNamespaces(xml)
  check?.(xml)
  const document = new DOMParser().parseFromString(xml, 'application/xml')
  if (document.getElementsByTagNameNS('*', 'parsererror').length > 0) {
    throw new ImportReadError('workbook', 'not_a_workbook')
  }
  return document.documentElement
}

/** The elements directly in `parent` with this name, whatever their prefix. */
export function childrenNamed(parent: Element, name: string): Element[] {
  const children: Element[] = []
  for (let child = parent.firstElementChild; child; child = child.nextElementSibling) {
    if (child.localName === name) children.push(child)
  }
  return children
}

export function childNamed(parent: Element, name: string): Element | null {
  return childrenNamed(parent, name)[0] ?? null
}
