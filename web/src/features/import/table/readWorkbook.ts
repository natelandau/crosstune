import { CellCounter } from '../readLimits'
import {
  readSharedStrings,
  readSheetRows,
  refuseManySharedStrings,
  type CellSettings,
  type SheetRows,
} from './sheetRows'
import { findDateStyles } from './dateStyles'
import { ImportReadError } from '../importReadError'
import type { Workbook } from './workbook'
import { childNamed, childrenNamed, parseXml } from './workbookXml'
import { partKey, ZipParts } from './zipParts'

const COMPOUND_FILE_START = [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1]
const ENCRYPTED_PACKAGE = Array.from('EncryptedPackage', (letter) => [
  letter.charCodeAt(0),
  0,
]).flat()

const PACKAGE_RELATIONSHIPS = '_rels/.rels'
/** The namespaces of the `id` that ties a tab to its part, one for each form of the format. */
const RELATIONSHIP_NAMESPACES = [
  'http://schemas.openxmlformats.org/officeDocument/2006/relationships',
  'http://purl.oclc.org/ooxml/officeDocument/relationships',
]
// No real file has a longer one. Every target is joined to the folder of this name.
const LONGEST_WORKBOOK_PART_NAME = 255
const HIDDEN_STATES: ReadonlySet<string | null> = new Set(['hidden', 'veryHidden'])

interface Relationship {
  id: string
  type: string
  /** The name of the part it leads to, from the root of the file. */
  part: string
}

function holdsAt(bytes: Uint8Array, wanted: readonly number[], start: number): boolean {
  return wanted.every((byte, offset) => bytes[start + offset] === byte)
}

function holds(bytes: Uint8Array, wanted: readonly number[]): boolean {
  const [first = 0] = wanted
  let start = bytes.indexOf(first)
  while (start >= 0) {
    if (holdsAt(bytes, wanted, start)) return true
    start = bytes.indexOf(first, start + 1)
  }
  return false
}

/** The folder of a part, with a `/` at its end, or empty for the root. */
function folderOf(part: string): string {
  return part.slice(0, part.lastIndexOf('/') + 1)
}

function resolveTarget(target: string, folder: string): string {
  const path: string[] = []
  for (const step of (target.startsWith('/') ? target : folder + target).split('/')) {
    if (step === '..') path.pop()
    else if (step !== '' && step !== '.') path.push(step)
  }
  return path.join('/')
}

/** Read the relationships in the part `rels`, whose targets count from `folder`. */
function readRelationships(parts: ZipParts, rels: string, folder: string): Relationship[] {
  return childrenNamed(parseXml(parts.read(rels)), 'Relationship').map((relationship) => ({
    id: relationship.getAttribute('Id') ?? '',
    type: relationship.getAttribute('Type') ?? '',
    part: resolveTarget(relationship.getAttribute('Target') ?? '', folder),
  }))
}

function relationshipId(sheet: Element): string | null {
  const ids = RELATIONSHIP_NAMESPACES.map((namespace) => sheet.getAttributeNS(namespace, 'id'))
  return ids.find((id) => id !== null) ?? null
}

/** Find the visible tabs that hold cells, and the part of each. */
function findTabs(workbook: Element, relationships: readonly Relationship[]) {
  // The first of two with the same ID counts.
  const byId = new Map<string | null, Relationship>(
    [...relationships].reverse().map((relationship) => [relationship.id, relationship]),
  )
  const sheets = childNamed(workbook, 'sheets')
  return (sheets ? childrenNamed(sheets, 'sheet') : []).flatMap((sheet) => {
    if (HIDDEN_STATES.has(sheet.getAttribute('state'))) return []
    const relationship = byId.get(relationshipId(sheet))
    if (!relationship) throw new ImportReadError('workbook', 'not_a_workbook')
    if (!relationship.type.endsWith('/worksheet')) return []
    return [{ name: sheet.getAttribute('name') ?? '', part: relationship.part }]
  })
}

function readDateStyles(parts: ZipParts, part: string): ReadonlySet<string> {
  try {
    return findDateStyles(parseXml(parts.read(part)))
  } catch (error) {
    // The cells can be read without this part, and a date is then a number.
    if (error instanceof ImportReadError && error.reason === 'not_a_workbook') return new Set()
    throw error
  }
}

/**
 * Read an Excel file into its tabs of cells. Call it through `openWorkbook`, which loads this
 * module only when there is a file to read. Throws an `ImportReadError` for any file that is not a
 * whole workbook, needs a password, or unpacks to too much.
 */
export function readWorkbook(bytes: Uint8Array): Workbook {
  if (holdsAt(bytes, COMPOUND_FILE_START, 0)) {
    throw new ImportReadError(
      'workbook',
      holds(bytes, ENCRYPTED_PACKAGE) ? 'password_protected' : 'not_a_workbook',
    )
  }

  const parts = new ZipParts(bytes)
  const workbookPart = readRelationships(parts, PACKAGE_RELATIONSHIPS, '').find(({ type }) =>
    type.endsWith('/officeDocument'),
  )?.part
  if (workbookPart === undefined) throw new ImportReadError('workbook', 'not_a_workbook')
  if (workbookPart.length > LONGEST_WORKBOOK_PART_NAME) {
    throw new ImportReadError('workbook', 'too_large')
  }
  const workbook = parseXml(parts.read(workbookPart))
  if (workbook.localName !== 'workbook') throw new ImportReadError('workbook', 'not_a_workbook')

  const folder = folderOf(workbookPart)
  const rels = `${folder}_rels/${workbookPart.slice(folder.length)}.rels`
  const relationships = readRelationships(parts, rels, folder)
  const tabs = findTabs(workbook, relationships)
  if (tabs.length === 0) throw new ImportReadError('workbook', 'not_a_workbook')
  const stringsPart = relationships.find(({ type }) => type.endsWith('/sharedStrings'))?.part

  // Unpacked before any is parsed, so a file that is too large is refused early.
  for (const { part } of tabs) parts.read(part)
  const sharedStrings =
    stringsPart === undefined
      ? []
      : readSharedStrings(parseXml(parts.read(stringsPart), refuseManySharedStrings))

  const stylesPart = relationships.find(({ type }) => type.endsWith('/styles'))?.part
  const date1904 = childNamed(workbook, 'workbookPr')?.getAttribute('date1904') ?? ''
  const settings: CellSettings = {
    sharedStrings,
    dateStyles: stylesPart === undefined ? new Set() : readDateStyles(parts, stylesPart),
    date1904: date1904 === '1' || date1904 === 'true',
  }

  const counter = new CellCounter('workbook')
  const sheets = new Map<string, SheetRows>()
  /** Read a part once. Tabs that name the same part share its rows, and each counts them. */
  const readRowsOf = (part: string): string[][] => {
    const key = partKey(part)
    const known = sheets.get(key)
    if (known) {
      counter.add(known.cellCount, known.characterCount)
      return known.rows
    }
    const sheet = readSheetRows(parseXml(parts.read(part)), settings, counter)
    sheets.set(key, sheet)
    return sheet.rows
  }

  return {
    tabs: tabs.map(({ name, part }) => ({ name, rows: readRowsOf(part) })),
    date1904: settings.date1904,
  }
}
