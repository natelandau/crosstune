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

/** Parse a part of a workbook, and return its root element. */
export function parseXml(bytes: Uint8Array): Element {
  const text = decodeXml(bytes)
  // An entity in a DOCTYPE can unpack to more than the memory holds.
  if (text.includes('<!DOCTYPE')) throw new ImportReadError('workbook', 'not_a_workbook')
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
