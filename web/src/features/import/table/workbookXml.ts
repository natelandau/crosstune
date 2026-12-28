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

interface XmlText {
  /** The XML with no comments or instructions, because Safari hangs on millions of them. */
  xml: string
  /** The same with no CDATA, so each `<` starts a tag. */
  tags: string
}

const CLOSINGS: Readonly<Record<string, string>> = {
  '<!--': '-->',
  '<![CDATA[': ']]>',
  '<?': '?>',
}
const NOT_A_TAG = /<!--|<!\[CDATA\[|<\?(?!xml[\s?])/g

function withoutComments(text: string): XmlText {
  const xml: string[] = []
  const tags: string[] = []
  let from = 0
  NOT_A_TAG.lastIndex = 0
  for (let match = NOT_A_TAG.exec(text); match; match = NOT_A_TAG.exec(text)) {
    const [opening] = match
    const closing = CLOSINGS[opening] ?? ''
    const close = text.indexOf(closing, match.index + opening.length)
    if (close < 0) throw new ImportReadError('workbook', 'not_a_workbook')
    const end = close + closing.length
    const before = text.slice(from, match.index)
    xml.push(before)
    tags.push(before)
    if (opening === '<![CDATA[') xml.push(text.slice(match.index, end))
    from = end
    NOT_A_TAG.lastIndex = end
  }
  const rest = text.slice(from)
  return { xml: xml.join('') + rest, tags: tags.join('') + rest }
}

// Safari takes the square of this number to parse an element. Excel writes fewer than 100.
const MOST_ATTRIBUTES = 256
const SHORTEST_ATTRIBUTE = ' a=""'.length

// Safari looks through every namespace in scope for each name, and nested elements add theirs. Some
// programs write one or two on every element, so only an element with more counts.
const MOST_NAMESPACES = 1_000
const USUAL_NAMESPACES_OF_ELEMENT = 2

const TAG_NAME = /<[^\s<>/]+/y
const ATTRIBUTE = /\s+([^\s=<>"'/]+)\s*=\s*(?:"[^"]*"|'[^']*')/y
const NAMESPACE = /\sxmlns[:=]/g
const NAMESPACE_NAME = /^xmlns(?::|$)/

/** The names of the attributes in a start tag, up to one more than the limit. */
function attributeNames(xml: string, tagStart: number): string[] {
  TAG_NAME.lastIndex = tagStart
  if (!TAG_NAME.test(xml)) return []
  ATTRIBUTE.lastIndex = TAG_NAME.lastIndex
  const names: string[] = []
  while (names.length <= MOST_ATTRIBUTES) {
    const name = ATTRIBUTE.exec(xml)?.[1]
    if (name === undefined) break
    names.push(name)
  }
  return names
}

function refuseManyAttributes(xml: string): void {
  let start = xml.indexOf('<')
  while (start >= 0) {
    const next = xml.indexOf('<', start + 1)
    const length = (next < 0 ? xml.length : next) - start
    if (
      length > MOST_ATTRIBUTES * SHORTEST_ATTRIBUTE &&
      attributeNames(xml, start).length > MOST_ATTRIBUTES
    ) {
      throw new ImportReadError('workbook', 'too_large')
    }
    start = next
  }
}

function refuseManyNamespaces(xml: string): void {
  let total = 0
  NAMESPACE.lastIndex = 0
  for (;;) {
    const match = NAMESPACE.exec(xml)
    if (!match) return
    const names = attributeNames(xml, xml.lastIndexOf('<', match.index))
    const namespaces = names.filter((name) => NAMESPACE_NAME.test(name)).length
    total += Math.max(0, namespaces - USUAL_NAMESPACES_OF_ELEMENT)
    if (total > MOST_NAMESPACES) throw new ImportReadError('workbook', 'too_large')
    // The text after the tag can hold the same words, so go on at the next tag.
    const next = xml.indexOf('<', match.index)
    if (next < 0) return
    NAMESPACE.lastIndex = next
  }
}

/**
 * Parse a part of a workbook, and return its root element. `check` can refuse its tags before
 * they are parsed.
 */
export function parseXml(bytes: Uint8Array, check?: (tags: string) => void): Element {
  const text = decodeXml(bytes)
  const { xml, tags } = withoutComments(text)
  // An entity in a DOCTYPE can unpack to more than the memory holds. Leaving out a comment can join
  // the two halves of one.
  if (text.includes('<!DOCTYPE') || xml.includes('<!DOCTYPE')) {
    throw new ImportReadError('workbook', 'not_a_workbook')
  }
  refuseManyAttributes(tags)
  refuseManyNamespaces(tags)
  check?.(tags)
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
