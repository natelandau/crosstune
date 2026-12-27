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

// Safari takes the square of this number to parse an element. Excel writes fewer than 100.
const MOST_ATTRIBUTES = 256
const SHORTEST_ATTRIBUTE = ' a=""'.length

const TAG_NAME = /<[^\s<>/]+/y
const ATTRIBUTE = /\s+[^\s=<>"'/]+\s*=\s*(?:"[^"]*"|'[^']*')/y

function countAttributes(xml: string, tagStart: number): number {
  TAG_NAME.lastIndex = tagStart
  if (!TAG_NAME.test(xml)) return 0
  ATTRIBUTE.lastIndex = TAG_NAME.lastIndex
  let count = 0
  while (count <= MOST_ATTRIBUTES && ATTRIBUTE.test(xml)) count += 1
  return count
}

function refuseManyAttributes(xml: string): void {
  let start = xml.indexOf('<')
  while (start >= 0) {
    const next = xml.indexOf('<', start + 1)
    const length = (next < 0 ? xml.length : next) - start
    if (
      length > MOST_ATTRIBUTES * SHORTEST_ATTRIBUTE &&
      countAttributes(xml, start) > MOST_ATTRIBUTES
    ) {
      throw new ImportReadError('workbook', 'too_large')
    }
    start = next
  }
}

// Safari looks through every namespace in scope for each name, and nested elements add theirs. Some
// programs write one or two on every element, so only an element with more counts.
const MOST_NAMESPACES = 1_000
const USUAL_NAMESPACES_OF_ELEMENT = 2
const NAMESPACE = /\sxmlns[:=]/g

function refuseManyNamespaces(xml: string): void {
  let tagStart = -1
  let ofElement = 0
  let total = 0
  for (const { index } of xml.matchAll(NAMESPACE)) {
    const start = xml.lastIndexOf('<', index)
    if (start !== tagStart) ofElement = 0
    tagStart = start
    ofElement += 1
    if (ofElement > USUAL_NAMESPACES_OF_ELEMENT) total += 1
    if (total > MOST_NAMESPACES) throw new ImportReadError('workbook', 'too_large')
  }
}

/**
 * Parse a part of a workbook, and return its root element. `check` can refuse the text before it
 * is parsed.
 */
export function parseXml(bytes: Uint8Array, check?: (xml: string) => void): Element {
  const text = decodeXml(bytes)
  // An entity in a DOCTYPE can unpack to more than the memory holds.
  if (text.includes('<!DOCTYPE')) throw new ImportReadError('workbook', 'not_a_workbook')
  refuseManyAttributes(text)
  refuseManyNamespaces(text)
  check?.(text)
  const document = new DOMParser().parseFromString(text, 'application/xml')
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
