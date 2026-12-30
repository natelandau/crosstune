import { vi } from 'vitest'
import type {
  Google,
  GoogleApis,
  PickerAnswer,
  PickerLoadOptions,
  TokenAnswer,
  TokenClientConfig,
} from '../features/import/google/googleApis'

const TOKEN = 'fake-access-token'

/** A tab of a fake spreadsheet, as Google's Sheets API describes it. */
export interface FakeTab {
  title: string
  values?: unknown[][]
  sheetType?: string
  hidden?: boolean
  columnCount?: number
  /** The rows of the grid, which can go far past the last row of `values`. */
  rowCount?: number
}

/** The rows of one tab that a request asks for. */
interface AskedRange {
  sheetId: number
  startRowIndex: number
  endRowIndex: number
}

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json' },
  })

/**
 * A `fetch` that answers as Google's Sheets API does for one spreadsheet. A `status` refuses every
 * request.
 */
export function fakeSheetsFetch(tabs: readonly FakeTab[], status = 200) {
  return vi.fn<typeof fetch>(async (input, init) => {
    if (status !== 200) return json({ error: { message: 'refused' } }, status)
    if (!String(input).includes('values:batchGetByDataFilter')) {
      return json({
        properties: { title: 'My Tunes' },
        sheets: tabs.map((tab, sheetId) => {
          const { title, sheetType = 'GRID', hidden, columnCount = 26, rowCount = 1000 } = tab
          const gridProperties = { columnCount, rowCount }
          return { properties: { sheetId, title, sheetType, hidden, gridProperties } }
        }),
      })
    }
    const { dataFilters } = JSON.parse(String(init?.body)) as {
      dataFilters: { gridRange: AskedRange }[]
    }
    return json({
      // In another order than the request's, and with no zeros, as Google leaves them out.
      valueRanges: dataFilters.toReversed().map(({ gridRange }) => {
        const { sheetId, startRowIndex, endRowIndex } = gridRange
        return {
          valueRange: { values: tabs[sheetId]?.values?.slice(startRowIndex, endRowIndex) },
          dataFilters: [
            {
              gridRange: {
                sheetId: sheetId || undefined,
                startRowIndex: startRowIndex || undefined,
                endRowIndex,
              },
            },
          ],
        }
      }),
    })
  })
}

/**
 * Google's sign-in and Picker, driven by the test. The Picker is a button on the page that takes
 * the focus, as the real one does.
 */
export function fakeGoogle({ pickerLoads = true }: { pickerLoads?: boolean } = {}) {
  let isPickerLoading = pickerLoads
  let client: TokenClientConfig | null = null
  let answerPicker: ((answer: PickerAnswer) => void) | null = null
  const pickerSetup: { appId?: string; key?: string; token?: string } = {}
  const requestAccessToken = vi.fn<() => void>()

  class Builder {
    addView = () => this
    setAppId = (appId: string) => {
      pickerSetup.appId = appId
      return this
    }
    setDeveloperKey = (key: string) => {
      pickerSetup.key = key
      return this
    }
    setOAuthToken = (token: string) => {
      pickerSetup.token = token
      return this
    }
    setCallback = (callback: (answer: PickerAnswer) => void) => {
      answerPicker = callback
      return this
    }
    build = () => {
      const element = document.createElement('button')
      element.textContent = 'Fake Google Picker'
      return {
        setVisible: (isVisible: boolean) => {
          if (!isVisible) return
          document.body.append(element)
          element.focus()
        },
        dispose: () => {
          element.remove()
          answerPicker = null
        },
      }
    }
  }

  const accounts: Google['accounts'] = {
    oauth2: {
      initTokenClient: (config) => {
        client = config
        return { requestAccessToken }
      },
      hasGrantedAllScopes: ({ scope }, wanted) => (scope ?? '').split(' ').includes(wanted),
    },
  }
  const picker: Google['picker'] = {
    Action: { PICKED: 'picked', CANCEL: 'cancel', ERROR: 'error' },
    ViewId: { SPREADSHEETS: 'spreadsheets' },
    DocsViewMode: { LIST: 'list' },
    DocsView: class {
      setMode = () => this
    },
    PickerBuilder: Builder,
  }
  // The Picker is there only once `gapi` has loaded it.
  const google = { accounts } as Google
  const apis: GoogleApis = {
    google,
    gapi: {
      load: (_: string, { callback, onerror }: PickerLoadOptions) => {
        if (!isPickerLoading) return onerror()
        google.picker = picker
        callback()
      },
    },
  }

  return {
    apis,
    requestAccessToken,
    /** Lets the Picker load from now on. */
    letPickerLoad: () => (isPickerLoading = true),
    config: () => client,
    allow: () => client?.callback({ access_token: TOKEN, scope: client.scope }),
    answer: (answer: TokenAnswer) => client?.callback(answer),
    /** Ends the sign-in window with no answer. */
    fail: (type: string) => client?.error_callback({ type }),
    /** What the Picker was given. */
    pickerSetup,
    isPickerOpen: () => answerPicker !== null,
    pick: (id = 'sheet-id') => answerPicker?.({ action: 'picked', docs: [{ id }] }),
    cancelPicker: () => answerPicker?.({ action: 'cancel' }),
  }
}
