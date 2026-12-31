import { SHEETS_API_ORIGIN } from '../../../config'
import { isBlankTable } from '../blankTable'
import { ImportReadError } from '../importReadError'
import { CellCounter, MOST_COLUMNS, refuseLongText } from '../readLimits'
import { replaceUnstorableCharacters } from '../replaceUnstorableCharacters'
import { readRows } from '../table/cells'
import { readDate } from '../table/dates'
import { numberText } from '../table/numberText'
import type { Workbook, WorkbookTab } from '../table/workbook'
import type { Google } from './googleApis'

/** Lets the app open only the files that the person picks. */
const PICKED_FILES_SCOPE = 'https://www.googleapis.com/auth/drive.file'

/**
 * The most cells of the grid that one request asks for, so a very large sheet is refused after a
 * few of its rows. An ordinary tab fits in one request with others. One tab with the 10 million
 * cells that Google allows takes 40 requests, under the 60 a minute that it answers.
 */
const CELLS_IN_REQUEST = 250_000

/** How long one request gets. */
const REQUEST_TIMEOUT_MS = 30_000

/** What a cell shows in place of a value that its formula could not give. */
const ERROR_VALUES: ReadonlySet<unknown> = new Set([
  '#DIV/0!',
  '#ERROR!',
  '#N/A',
  '#NAME?',
  '#NULL!',
  '#NUM!',
  '#REF!',
  '#VALUE!',
])

/** The public values that name this app to Google. */
export interface GoogleSettings {
  clientId: string
  pickerKey: string
  projectNumber: string
}

/** Read the settings of this build, or null when one is missing and no sheet can be opened. */
export function googleSettings(env: ImportMetaEnv = import.meta.env): GoogleSettings | null {
  const clientId = env.VITE_GOOGLE_CLIENT_ID
  const pickerKey = env.VITE_GOOGLE_PICKER_KEY
  const projectNumber = env.VITE_GOOGLE_PROJECT_NUMBER
  return clientId && pickerKey && projectNumber ? { clientId, pickerKey, projectNumber } : null
}

/** Why no sheet was read. `blocked` is a sign-in window that the browser did not open. */
export type SheetFailure = 'refused' | 'blocked' | 'too_large' | 'no_tunes' | 'unavailable'

export type SheetAccess = { kind: 'given'; token: string } | SheetStop
export type SheetPick = { kind: 'picked'; id: string } | SheetStop
export type SheetRead = { kind: 'read'; workbook: Workbook; title: string } | SheetStop
/** Why there is no sheet. `cause` is set when Google was too slow for the app or for itself. */
export type SheetStop =
  | { kind: Exclude<SheetFailure, 'unavailable'> | 'cancelled' }
  | { kind: 'unavailable'; cause?: 'timed_out' }

/** Settle `promise` as `cancelled` when the person leaves, as Google's windows then never answer. */
function untilLeft<Answer>(signal: AbortSignal, promise: Promise<Answer>) {
  return new Promise<Answer | SheetStop>((resolve, reject) => {
    if (signal.aborted) resolve({ kind: 'cancelled' })
    signal.addEventListener('abort', () => resolve({ kind: 'cancelled' }), { once: true })
    promise.then(resolve, reject)
  })
}

/**
 * Open the window where the person signs in to Google and gives access to one sheet. Call it in a
 * click: it opens the window before it returns, and browsers block one that opens later.
 */
export function askForAccess(
  google: Google,
  { clientId }: GoogleSettings,
  signal: AbortSignal,
): Promise<SheetAccess> {
  const { oauth2 } = google.accounts
  const answer = new Promise<SheetAccess>((resolve) => {
    const client = oauth2.initTokenClient({
      client_id: clientId,
      scope: PICKED_FILES_SCOPE,
      // The token must open the picked sheet and nothing else that the account ever allowed.
      include_granted_scopes: false,
      callback: (answer) => {
        const token = answer.access_token
        if (token && oauth2.hasGrantedAllScopes(answer, PICKED_FILES_SCOPE)) {
          resolve({ kind: 'given', token })
        } else {
          const isRefused = token !== undefined || answer.error === 'access_denied'
          resolve({ kind: isRefused ? 'refused' : 'unavailable' })
        }
      },
      error_callback: ({ type }) => {
        if (type === 'popup_closed') resolve({ kind: 'cancelled' })
        else resolve({ kind: type === 'popup_failed_to_open' ? 'blocked' : 'unavailable' })
      },
    })
    client.requestAccessToken()
  })
  return untilLeft(signal, answer)
}

/** Show the person's spreadsheets in Google's Picker, until they pick one or leave. */
export async function pickSheet(
  { picker }: Google,
  { pickerKey, projectNumber }: GoogleSettings,
  token: string,
  signal: AbortSignal,
): Promise<SheetPick> {
  const { Action, DocsView, DocsViewMode, PickerBuilder, ViewId } = picker
  let answered: (pick: SheetPick) => void = () => {}
  const answer = new Promise<SheetPick>((resolve) => (answered = resolve))
  const dialog = new PickerBuilder()
    // The access gives no pictures of the files, which the other mode shows.
    .addView(new DocsView(ViewId.SPREADSHEETS).setMode(DocsViewMode.LIST))
    .setAppId(projectNumber)
    .setDeveloperKey(pickerKey)
    .setOAuthToken(token)
    .setCallback(({ action, docs }) => {
      const id = docs?.[0]?.id
      if (action === Action.PICKED && id !== undefined) answered({ kind: 'picked', id })
      else if (action === Action.CANCEL) answered({ kind: 'cancelled' })
      else if (action === Action.ERROR) answered({ kind: 'unavailable' })
    })
    .build()
  try {
    dialog.setVisible(true)
    return await untilLeft(signal, answer)
  } finally {
    dialog.dispose()
  }
}

/** A request to Google that failed. It holds the status only, never what the sheet holds. */
class SheetsRequestError extends Error {
  /** Null when no whole answer came. */
  readonly status: number | null
  readonly isTimedOut: boolean

  constructor(status: number | null, isTimedOut = false) {
    super(`Expected Google Sheets to answer with 200, got ${status ?? 'no whole answer'}`)
    this.name = 'SheetsRequestError'
    this.status = status
    this.isTimedOut = isTimedOut
  }
}

async function requestJson<Body>(url: string, init: RequestInit): Promise<Body> {
  try {
    const response = await fetch(url, init)
    if (!response.ok) throw new SheetsRequestError(response.status)
    return (await response.json()) as Body
  } catch (error) {
    // WebKit reports a time limit as an AbortError. `readSheet` tells it from a person who left.
    const isTooSlow =
      error instanceof DOMException &&
      (error.name === 'TimeoutError' || error.name === 'AbortError')
    // The browser's own failure to send a request, and an answer that was cut off.
    if (isTooSlow || error instanceof TypeError || error instanceof SyntaxError) {
      throw new SheetsRequestError(null, isTooSlow)
    }
    throw error
  }
}

interface TabProperties {
  sheetId: number
  title: string
  sheetType?: string
  hidden?: boolean
  /** Only a tab of cells has them. */
  gridProperties?: { rowCount: number; columnCount: number }
}

/** Some cells of a tab. Each `end` is the place after the last one. */
interface GridRange {
  sheetId: number
  startRowIndex: number
  endRowIndex: number
  startColumnIndex: number
  endColumnIndex: number
}

interface SpreadsheetResponse {
  properties: { title: string }
  sheets?: { properties: TabProperties }[]
}

interface ValuesResponse {
  valueRanges?: {
    valueRange: { values?: unknown[][] }
    // Google leaves out a number that is 0.
    dataFilters: { gridRange: Partial<GridRange> }[]
  }[]
}

/** A number that is a date only if Google formats its cell as one. */
interface PossibleDate {
  /** The texts of the row that holds it. */
  row: string[]
  rowIndex: number
  columnIndex: number
  /** The day that the number counts to. */
  date: string
}

const cellsIn = ({ startRowIndex, endRowIndex, startColumnIndex, endColumnIndex }: GridRange) =>
  (endRowIndex - startRowIndex) * (endColumnIndex - startColumnIndex)

/** Split the rows of the tabs, in order, into ranges that one request can ask for. */
function rangesOfTabs(tabs: readonly TabProperties[]): GridRange[] {
  const ranges: GridRange[] = []
  for (const { sheetId, gridProperties } of tabs) {
    if (!gridProperties) continue
    const { rowCount } = gridProperties
    const columnCount = Math.min(gridProperties.columnCount, MOST_COLUMNS)
    const mostRows = Math.floor(CELLS_IN_REQUEST / columnCount)
    for (let row = 0; row < rowCount; row += mostRows) {
      ranges.push({
        sheetId,
        startRowIndex: row,
        endRowIndex: Math.min(row + mostRows, rowCount),
        startColumnIndex: 0,
        endColumnIndex: columnCount,
      })
    }
  }
  return ranges
}

/** Group items, in order, into requests that each ask for as many cells as they can. */
function groupByRequest<Item extends { range: GridRange }>(items: readonly Item[]): Item[][] {
  const requests: Item[][] = []
  let cells = Infinity
  for (const item of items) {
    const count = cellsIn(item.range)
    if (cells + count > CELLS_IN_REQUEST) {
      requests.push([])
      cells = 0
    }
    cells += count
    requests.at(-1)?.push(item)
  }
  return requests
}

/** The smallest range that holds every one of the dates, which are in the order of their rows. */
function rangeAround(sheetId: number, dates: readonly PossibleDate[]): GridRange | null {
  const first = dates[0]
  const last = dates.at(-1)
  if (!first || !last) return null
  let [startColumnIndex, endColumnIndex] = [Infinity, 0]
  for (const { columnIndex } of dates) {
    startColumnIndex = Math.min(startColumnIndex, columnIndex)
    endColumnIndex = Math.max(endColumnIndex, columnIndex + 1)
  }
  return {
    sheetId,
    startRowIndex: first.rowIndex,
    endRowIndex: last.rowIndex + 1,
    startColumnIndex,
    endColumnIndex,
  }
}

/** Read the visible tabs of a picked sheet, with the same rules and limits as for an Excel file. */
export async function readSheet(
  id: string,
  token: string,
  signal: AbortSignal,
): Promise<SheetRead> {
  const url = `${SHEETS_API_ORIGIN}/v4/spreadsheets/${encodeURIComponent(id)}`
  const request = <Body>(path: string, init?: RequestInit) =>
    requestJson<Body>(`${url}${path}`, {
      ...init,
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      signal: AbortSignal.any([signal, AbortSignal.timeout(REQUEST_TIMEOUT_MS)]),
    })
  try {
    const { properties, sheets = [] } = await request<SpreadsheetResponse>(
      '?fields=properties.title,sheets.properties(sheetId,title,sheetType,hidden,gridProperties(rowCount,columnCount))',
    )
    const visible = sheets
      .map((sheet) => sheet.properties)
      .filter(({ sheetType, hidden }) => sheetType === 'GRID' && !hidden)

    /** Read the values of each range, in the order of the ranges. */
    const requestValues = async (
      ranges: readonly GridRange[],
      dateTimeRenderOption: 'SERIAL_NUMBER' | 'FORMATTED_STRING',
    ): Promise<unknown[][][]> => {
      const { valueRanges = [] } = await request<ValuesResponse>('/values:batchGetByDataFilter', {
        method: 'POST',
        body: JSON.stringify({
          // By id, as Google does not say how to write a tab's name that has a quotation mark.
          dataFilters: ranges.map((gridRange) => ({ gridRange })),
          valueRenderOption: 'UNFORMATTED_VALUE',
          dateTimeRenderOption,
        }),
      })
      return ranges.map(({ sheetId, startRowIndex }) => {
        const found = valueRanges.find(({ dataFilters }) =>
          dataFilters.some(
            ({ gridRange }) =>
              (gridRange.sheetId ?? 0) === sheetId &&
              (gridRange.startRowIndex ?? 0) === startRowIndex,
          ),
        )
        return found?.valueRange.values ?? []
      })
    }

    const rowsOfTab = new Map(visible.map(({ sheetId }): [number, string[][]] => [sheetId, []]))
    const dateParts: { range: GridRange; dates: PossibleDate[] }[] = []
    // Counts between the requests, so the rows after a limit are never asked for.
    const counter = new CellCounter('workbook')
    for (const parts of groupByRequest(rangesOfTabs(visible).map((range) => ({ range })))) {
      const ranges = parts.map(({ range }) => range)
      const valuesOfRanges = await requestValues(ranges, 'SERIAL_NUMBER')
      for (const [index, { sheetId, startRowIndex }] of ranges.entries()) {
        const { rows, dates } = textRows(valuesOfRanges[index] ?? [], startRowIndex, counter)
        for (const row of rows) rowsOfTab.get(sheetId)?.push(row)
        const range = rangeAround(sheetId, dates)
        if (range) dateParts.push({ range, dates })
      }
    }
    // Google names the format of a cell only by writing a date or a time as a text. That text is in
    // the language of the sheet, so the day comes from the number.
    for (const parts of groupByRequest(dateParts)) {
      const shownInParts = await requestValues(
        parts.map(({ range }) => range),
        'FORMATTED_STRING',
      )
      for (const [index, { range, dates }] of parts.entries()) {
        for (const { row, rowIndex, columnIndex, date } of dates) {
          const shownRow = shownInParts[index]?.[rowIndex - range.startRowIndex]
          if (typeof shownRow?.[columnIndex - range.startColumnIndex] !== 'string') continue
          counter.add(0, date.length - (row[columnIndex] ?? '').length)
          row[columnIndex] = date
        }
      }
    }
    const tabs = visible.map(({ sheetId, title }): WorkbookTab => ({
      name: replaceUnstorableCharacters(title),
      rows: rowsOfTab.get(sheetId) ?? [],
    }))
    if (tabs.every(({ rows }) => isBlankTable(rows))) return { kind: 'no_tunes' }
    // The slow part of opening a tab, done while the person sees that the sheet is being read.
    for (const { rows } of tabs) readRows(rows)
    return { kind: 'read', title: properties.title, workbook: { tabs, date1904: false } }
  } catch (error) {
    if (signal.aborted) return { kind: 'cancelled' }
    if (error instanceof ImportReadError) return { kind: 'too_large' }
    if (error instanceof SheetsRequestError) {
      if (error.isTimedOut || error.status === GATEWAY_TIMEOUT) {
        return { kind: 'unavailable', cause: 'timed_out' }
      }
      return { kind: NO_ACCESS_STATUSES.has(error.status) ? 'refused' : 'unavailable' }
    }
    throw error
  }
}

const GATEWAY_TIMEOUT = 504

/** 404 is how Google answers for a sheet that the access does not cover. */
const NO_ACCESS_STATUSES: ReadonlySet<number | null> = new Set([401, 403, 404])

function cellText(value: unknown): string {
  if (typeof value === 'number') return numberText(value)
  if (typeof value === 'boolean') return value ? 'TRUE' : 'FALSE'
  if (typeof value !== 'string' || ERROR_VALUES.has(value) || value.trim() === '') return ''
  return replaceUnstorableCharacters(value.replace(/\r\n?/g, '\n'))
}

/**
 * The rows that hold any text, each up to its last cell with text, and the numbers in them that can
 * be dates. The first of `values` is the row at `startRowIndex` of the tab.
 */
function textRows(
  values: readonly unknown[][],
  startRowIndex: number,
  counter: CellCounter,
): { rows: string[][]; dates: PossibleDate[] } {
  const rows: string[][] = []
  const dates: PossibleDate[] = []
  for (const [index, cells] of values.entries()) {
    const texts = cells.map(cellText)
    const row = texts.slice(0, texts.findLastIndex((text) => text !== '') + 1)
    if (row.length === 0) continue
    for (const text of row) refuseLongText(text, 'workbook')
    counter.add(
      row.length,
      row.reduce((length, text) => length + text.length, 0),
    )
    rows.push(row)
    for (const [columnIndex, text] of row.entries()) {
      const date = typeof cells[columnIndex] === 'number' ? readDate(text, null, false) : null
      if (date !== null) dates.push({ row, rowIndex: startRowIndex + index, columnIndex, date })
    }
  }
  return { rows, dates }
}
