import {
  FILE_LOCKED,
  FILE_NOT_READABLE,
  FILE_TOO_LARGE,
  NO_TUNES_IN_FILE,
  READER_NOT_LOADED,
} from './importCopy'
import type { FoundData } from './importPages'
import { readList } from './readList'
import { readTextFile, textSourceOf } from './readTextFile'
import { ReaderLoadError } from './table/loadReader'
import { openWorkbook } from './table/openWorkbook'
import { parseDelimited } from './table/parseDelimited'
import { WorkbookError, type WorkbookErrorReason } from './table/workbook'

/** What the file picker offers for a file import. */
export const IMPORT_FILE_TYPES = '.xlsx,.csv,.tsv,.txt'

const WORKBOOK_ERRORS: Readonly<Record<WorkbookErrorReason, string>> = {
  password_protected: FILE_LOCKED,
  not_a_workbook: FILE_NOT_READABLE,
  too_large: FILE_TOO_LARGE,
}

// By name, not type: browsers disagree on the type of a CSV file, and name none for some files.
const isWorkbookName = (name: string) => /\.xlsx$/i.test(name)

export function isPhoto({ name, type }: File): boolean {
  return type.startsWith('image/') || /\.(jpe?g|png|webp|hei[cf])$/i.test(name)
}

export function isImportFile({ name }: File): boolean {
  return isWorkbookName(name) || textSourceOf(name) !== null
}

async function readFile(file: File): Promise<FoundData> {
  if (isWorkbookName(file.name)) {
    const workbook = await openWorkbook(new Uint8Array(await file.arrayBuffer()))
    return { kind: 'workbook', workbook, title: file.name.replace(/\.xlsx$/i, '') }
  }
  const text = await readTextFile(file)
  if (textSourceOf(file.name) === 'paste') return { kind: 'tunes', tunes: readList(text).tunes }
  const rows = parseDelimited(text, 'file')
  return {
    kind: 'table',
    table: { rows, fromMarkdown: false, date1904: false, otherTunes: [] },
  }
}

const isEmptyFile = (found: FoundData) =>
  (found.kind === 'table' && found.table.rows.length === 0) ||
  (found.kind === 'workbook' && found.workbook.tabs.length === 0)

/**
 * Read a spreadsheet, CSV, or text file that the person chose. A failure throws an error whose
 * message is for the person.
 */
export async function openImportFile(file: File): Promise<FoundData> {
  let found: FoundData
  try {
    found = await readFile(file)
  } catch (error) {
    if (error instanceof WorkbookError) {
      throw new Error(WORKBOOK_ERRORS[error.reason], { cause: error })
    }
    if (error instanceof ReaderLoadError) throw new Error(READER_NOT_LOADED, { cause: error })
    throw error
  }
  if (isEmptyFile(found)) throw new Error(NO_TUNES_IN_FILE)
  return found
}
