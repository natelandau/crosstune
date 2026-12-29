import { isBlankTable } from './blankTable'
import {
  FILE_LOCKED,
  FILE_NOT_READABLE,
  NO_TUNES_IN_FILE,
  ONE_FILE_ONLY,
  PASTE_TOO_LARGE,
  READER_NOT_LOADED,
  TEXT_FILE_TOO_LARGE,
  WORKBOOK_TOO_LARGE,
  fileTooLarge,
  unknownFileKind,
} from './importCopy'
import type { FoundData } from './importPages'
import { ImportReadError, NoTunesError, type ReadFailure } from './importReadError'
import { readPastedText, tableFound } from './readPastedText'
import { readTextFile, textSourceOf } from './readTextFile'
import { ReaderLoadError } from './table/loadReader'
import { readRows } from './table/cells'
import { openWorkbook } from './table/openWorkbook'
import { parseDelimited } from './table/parseDelimited'
import { textKey } from './textKey'

/** What the file picker offers for a file import. */
export const IMPORT_FILE_TYPES = '.xlsx,.csv,.tsv,.txt'

/** The largest spreadsheet, CSV, or text file that an import reads. */
export const MAX_FILE_BYTES = 10_000_000

const PHOTO_TYPES: ReadonlySet<string> = new Set([
  'image/jpeg',
  'image/png',
  'image/webp',
  'image/heic',
  'image/heif',
])

const READ_ERRORS: Readonly<Record<ReadFailure, string>> = {
  password_protected: FILE_LOCKED,
  not_a_workbook: FILE_NOT_READABLE,
  not_a_text: FILE_NOT_READABLE,
  too_large: WORKBOOK_TOO_LARGE,
}

/** Where the person gave what an import reads. */
type GivenAs = 'file' | 'paste'

/** Why a file or a pasted text cannot be read, in words for the person. */
export function readErrorMessage({ source, reason }: ImportReadError, givenAs: GivenAs): string {
  if (source === 'workbook' || reason !== 'too_large') return READ_ERRORS[reason]
  return givenAs === 'paste' ? PASTE_TOO_LARGE : TEXT_FILE_TOO_LARGE
}

// By name, not type: browsers disagree on the type of a CSV file, and name none for some files.
const isWorkbookName = (name: string) => /\.xlsx$/i.test(name)

// By name only when there is no type, as some browsers give none for a HEIC photo.
export function isPhoto({ name, type }: File): boolean {
  return type === '' ? /\.(jpe?g|png|webp|hei[cf])$/i.test(name) : PHOTO_TYPES.has(type)
}

function isImportFile({ name }: File): boolean {
  return isWorkbookName(name) || textSourceOf(name) !== null
}

function extensionOf(name: string): string | null {
  return /[^.]\.([a-z0-9]+)$/i.exec(name)?.[1]?.toLowerCase() ?? null
}

/**
 * Why files that were chosen or dropped together cannot be imported, in words for the person, or
 * null for photos or one file to read. Check it before anything is read or replaced.
 */
export function refusalOf(files: readonly File[]): string | null {
  const unknown = files.find((file) => !isPhoto(file) && !isImportFile(file))
  if (unknown) return unknownFileKind(extensionOf(unknown.name))
  if (files.every(isPhoto)) return null
  if (files.length > 1) return ONE_FILE_ONLY
  return files.some(({ size }) => size > MAX_FILE_BYTES) ? fileTooLarge(MAX_FILE_BYTES) : null
}

const ZIP_START = [0x50, 0x4b, 0x03, 0x04]

/** Whether a file is a ZIP file, as an Excel file is, whatever its name says. */
async function isZipFile(file: File): Promise<boolean> {
  const start = new Uint8Array(await file.slice(0, ZIP_START.length).arrayBuffer())
  return ZIP_START.every((byte, index) => start[index] === byte)
}

async function readFile(file: File, signal?: AbortSignal): Promise<FoundData> {
  if (isWorkbookName(file.name) || (await isZipFile(file))) {
    const bytes = new Uint8Array(await file.arrayBuffer())
    signal?.throwIfAborted()
    const workbook = await openWorkbook(bytes, signal)
    // The slow part of opening a tab, done while the person sees that the file is being read.
    for (const { rows } of workbook.tabs) readRows(rows)
    return { kind: 'workbook', workbook, title: file.name.replace(/\.[a-z]+$/i, '') }
  }
  const text = await readTextFile(file)
  signal?.throwIfAborted()
  if (textSourceOf(file.name) === 'paste') return readPastedText(text)
  const rows = parseDelimited(text, 'file')
  const readKey = textKey(text)
  return tableFound({ rows, readKey, fromMarkdown: false, date1904: false, otherTunes: [] })
}

function hasNoTunes(found: FoundData): boolean {
  switch (found.kind) {
    case 'tunes':
      // AI can still find some in a list that it reads.
      return found.tunes.length === 0 && found.textForAI === undefined
    case 'table':
      return isBlankTable(found.table.rows) && found.table.otherTunes.length === 0
    case 'workbook':
      return found.workbook.tabs.every(({ rows }) => isBlankTable(rows))
  }
}

/**
 * Read a spreadsheet, CSV, or text file that the person chose. A failure throws an error whose
 * message is for the person. Aborting `signal` once the person leaves rejects with its reason, and
 * a file that is not opened yet stays closed.
 */
export async function openImportFile(file: File, signal?: AbortSignal): Promise<FoundData> {
  let found: FoundData
  try {
    found = await readFile(file, signal)
  } catch (error) {
    if (signal?.aborted) throw error
    if (error instanceof ImportReadError) {
      throw new Error(readErrorMessage(error, 'file'), { cause: error })
    }
    if (error instanceof ReaderLoadError) throw new Error(READER_NOT_LOADED, { cause: error })
    // The browser's own failure to read, such as for a file that moved or a folder.
    if (error instanceof DOMException) throw new Error(FILE_NOT_READABLE, { cause: error })
    throw error
  }
  if (hasNoTunes(found)) throw new NoTunesError(NO_TUNES_IN_FILE)
  return found
}
