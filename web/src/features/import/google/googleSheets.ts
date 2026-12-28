import { SHEETS_API_ORIGIN } from '../../../config'
import { isBlankTable } from '../blankTable'
import { ImportReadError } from '../importReadError'
import { CellCounter, MOST_COLUMNS, refuseLongText } from '../readLimits'
import { replaceNullCharacters } from '../replaceNullCharacters'
import { readRows } from '../table/cells'
import { numberText } from '../table/numberText'
import type { Workbook, WorkbookTab } from '../table/workbook'
import type { Google } from './googleApis'

/** Lets the app open only the files that the person picks. */
const PICKED_FILES_SCOPE = 'https://www.googleapis.com/auth/drive.file'

/** How many tabs one request asks for. */
const TABS_IN_REQUEST = 10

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
type SheetStop = { kind: SheetFailure | 'cancelled' }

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

  constructor(status: number | null) {
    super(`Expected Google Sheets to answer with 200, got ${status ?? 'no whole answer'}`)
    this.name = 'SheetsRequestError'
    this.status = status
  }
}

async function requestJson<Body>(url: string, init: RequestInit): Promise<Body> {
  try {
    const response = await fetch(url, init)
    if (!response.ok) throw new SheetsRequestError(response.status)
    return (await response.json()) as Body
  } catch (error) {
    // The browser's own failure to send a request, and an answer that was cut off.
    if (error instanceof TypeError || error instanceof SyntaxError) {
      throw new SheetsRequestError(null)
    }
    throw error
  }
}

interface TabProperties {
  sheetId: number
  title: string
  sheetType?: string
  hidden?: boolean
  gridProperties?: { columnCount?: number }
}

interface SpreadsheetResponse {
  properties: { title: string }
  sheets?: { properties: TabProperties }[]
}

interface ValuesResponse {
  valueRanges?: {
    valueRange: { values?: unknown[][] }
    // Google leaves out a `sheetId` of 0.
    dataFilters: { gridRange: { sheetId?: number } }[]
  }[]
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
      signal,
    })
  try {
    const { properties, sheets = [] } = await request<SpreadsheetResponse>(
      '?fields=properties.title,sheets.properties(sheetId,title,sheetType,hidden,gridProperties.columnCount)',
    )
    const visible = sheets
      .map((sheet) => sheet.properties)
      .filter(({ sheetType, hidden }) => sheetType === 'GRID' && !hidden)
    const tabs: WorkbookTab[] = []
    const counter = new CellCounter('workbook')
    for (let at = 0; at < visible.length; at += TABS_IN_REQUEST) {
      const asked = visible.slice(at, at + TABS_IN_REQUEST)
      const { valueRanges = [] } = await request<ValuesResponse>('/values:batchGetByDataFilter', {
        method: 'POST',
        body: JSON.stringify({
          // By id, as Google does not say how to write a tab's name that has a quotation mark.
          dataFilters: asked.map(({ sheetId, gridProperties }) => ({
            gridRange: {
              sheetId,
              startColumnIndex: 0,
              endColumnIndex: Math.min(gridProperties?.columnCount ?? MOST_COLUMNS, MOST_COLUMNS),
            },
          })),
          valueRenderOption: 'UNFORMATTED_VALUE',
          dateTimeRenderOption: 'SERIAL_NUMBER',
        }),
      })
      for (const { sheetId, title } of asked) {
        const range = valueRanges.find(({ dataFilters }) =>
          dataFilters.some(({ gridRange }) => (gridRange.sheetId ?? 0) === sheetId),
        )
        tabs.push({ name: title, rows: textRows(range?.valueRange.values ?? [], counter) })
      }
    }
    if (tabs.every(({ rows }) => isBlankTable(rows))) return { kind: 'no_tunes' }
    // The slow part of opening a tab, done while the person sees that the sheet is being read.
    for (const { rows } of tabs) readRows(rows)
    return { kind: 'read', title: properties.title, workbook: { tabs, date1904: false } }
  } catch (error) {
    if (signal.aborted) return { kind: 'cancelled' }
    if (error instanceof ImportReadError) return { kind: 'too_large' }
    if (error instanceof SheetsRequestError) {
      return { kind: NO_ACCESS_STATUSES.has(error.status) ? 'refused' : 'unavailable' }
    }
    throw error
  }
}

/** 404 is how Google answers for a sheet that the access does not cover. */
const NO_ACCESS_STATUSES: ReadonlySet<number | null> = new Set([401, 403, 404])

function cellText(value: unknown): string {
  if (typeof value === 'number') return numberText(value)
  if (typeof value === 'boolean') return value ? 'TRUE' : 'FALSE'
  if (typeof value !== 'string' || ERROR_VALUES.has(value) || value.trim() === '') return ''
  return replaceNullCharacters(value.replace(/\r\n?/g, '\n'))
}

/** The rows that hold any text, each up to its last cell with text. */
function textRows(values: readonly unknown[][], counter: CellCounter): string[][] {
  const rows: string[][] = []
  for (const cells of values) {
    const texts = cells.map(cellText)
    const row = texts.slice(0, texts.findLastIndex((text) => text !== '') + 1)
    if (row.length === 0) continue
    for (const text of row) refuseLongText(text, 'workbook')
    counter.add(
      row.length,
      row.reduce((length, text) => length + text.length, 0),
    )
    rows.push(row)
  }
  return rows
}
