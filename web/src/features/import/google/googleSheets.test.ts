import { afterEach, describe, expect, it, vi } from 'vitest'
import { fakeSheetsFetch, type FakeTab } from '../../../test/fakeGoogle'
import { MOST_CELL_CHARACTERS } from '../readLimits'
import { readSheet } from './googleSheets'

afterEach(() => {
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

function read(tabs: readonly FakeTab[], status?: number) {
  const fetch = fakeSheetsFetch(tabs, status)
  vi.stubGlobal('fetch', fetch)
  return { fetch, result: readSheet('sheet/id', 'a-token', new AbortController().signal) }
}

/** The body of a request for values. */
interface ValuesRequest {
  dataFilters: {
    gridRange: {
      sheetId: number
      startRowIndex: number
      endRowIndex: number
      startColumnIndex: number
      endColumnIndex: number
    }
  }[]
  dateTimeRenderOption: string
}

/**
 * Read one sheet as Google gives it when `shown` holds the cells that it formats as a date or a
 * time, by row and column, as it writes them in the language of the sheet.
 */
function readDated(tabs: readonly FakeTab[], shown: readonly Record<string, string>[]) {
  const answerNumbers = fakeSheetsFetch(tabs)
  const dateRequests: ValuesRequest[] = []
  vi.stubGlobal('fetch', async (input: string, init?: RequestInit) => {
    const request = init?.body ? (JSON.parse(String(init.body)) as ValuesRequest) : null
    if (request?.dateTimeRenderOption !== 'FORMATTED_STRING') return answerNumbers(input, init)
    dateRequests.push(request)
    return Response.json({
      valueRanges: request.dataFilters.map(({ gridRange }) => {
        const { sheetId, startRowIndex, endRowIndex, startColumnIndex, endColumnIndex } = gridRange
        const rows = tabs[sheetId]?.values?.slice(startRowIndex, endRowIndex) ?? []
        const values = rows.map((row, index) =>
          row
            .map((value, column) => shown[sheetId]?.[`${startRowIndex + index},${column}`] ?? value)
            .slice(startColumnIndex, endColumnIndex),
        )
        return { valueRange: { values }, dataFilters: [{ gridRange }] }
      }),
    })
  })
  return { dateRequests, result: readSheet('id', 'a-token', new AbortController().signal) }
}

describe('readSheet', () => {
  it('shows only the cells that Google formats as a date as one', async () => {
    const { dateRequests, result } = readDated(
      [
        {
          title: 'Plain',
          values: [
            ['BPM', 'Year'],
            [120, 2019],
          ],
        },
        {
          title: 'Dated',
          values: [
            [],
            ['Title', 'ID', 'Learned', 'Played', 'Length'],
            ['Lost Girl', 43586, 43586, 45000.75, 0.0625],
            [],
            ['Sally Ann', 43587, 43587],
          ],
        },
      ],
      [{}, { '2,2': '5/1/2019', '2,3': '15.03.2023 18:00', '2,4': '1:30:00', '4,2': '2 mai' }],
    )
    expect(await result).toMatchObject({
      workbook: {
        tabs: [
          {
            rows: [
              ['BPM', 'Year'],
              ['120', '2019'],
            ],
          },
          {
            rows: [
              ['Title', 'ID', 'Learned', 'Played', 'Length'],
              ['Lost Girl', '43586', '2019-05-01', '2023-03-15', '0.0625'],
              ['Sally Ann', '43587', '2019-05-02'],
            ],
          },
        ],
      },
    })
    // Only the part of the sheet that can hold a date is read again.
    expect(dateRequests.flatMap(({ dataFilters }) => dataFilters)).toEqual([
      {
        gridRange: {
          sheetId: 1,
          startRowIndex: 2,
          endRowIndex: 5,
          startColumnIndex: 1,
          endColumnIndex: 4,
        },
      },
    ])
  })

  it('reads the visible tabs of cells as a workbook of texts', async () => {
    const { result } = readDated(
      [
        {
          title: "Nate's Tunes",
          values: [
            ['Title', 'Key', 'Learned', 'Known'],
            [],
            ['Lost\r\nGirl', '', 45000, true, ' '],
            [' ', 0.1 + 0.2, '#N/A', false],
          ],
        },
        { title: 'Chart', sheetType: 'OBJECT' },
        { title: 'Old', hidden: true, values: [['Sally Ann']] },
        { title: 'Broken \ud83d', values: [['Cluck\ud83d Old Hen \ud83d\ude00']] },
        { title: 'Empty' },
      ],
      [],
    )
    expect(await result).toEqual({
      kind: 'read',
      title: 'My Tunes',
      workbook: {
        date1904: false,
        tabs: [
          {
            name: "Nate's Tunes",
            rows: [
              ['Title', 'Key', 'Learned', 'Known'],
              ['Lost\nGirl', '', '45000', 'TRUE'],
              ['', '0.3', '', 'FALSE'],
            ],
          },
          { name: 'Broken \ufffd', rows: [['Cluck\ufffd Old Hen \ud83d\ude00']] },
          { name: 'Empty', rows: [] },
        ],
      },
    })
  })

  it("sends the token only in a header, and only to Google's Sheets API", async () => {
    const { fetch, result } = read([{ title: 'Tunes', values: [['Lost Girl']] }])
    await result
    expect(fetch).toHaveBeenCalledTimes(2)
    for (const [url, init] of fetch.mock.calls) {
      expect(new URL(String(url)).origin).toBe('https://sheets.googleapis.com')
      expect(String(url)).not.toContain('a-token')
      expect(new Headers(init?.headers).get('Authorization')).toBe('Bearer a-token')
    }
  })

  it('asks for values that do not depend on how the sheet shows them', async () => {
    const { fetch, result } = read([{ title: 'Tunes', values: [['Lost Girl']] }])
    await result
    expect(JSON.parse(String(fetch.mock.lastCall?.[1]?.body))).toMatchObject({
      valueRenderOption: 'UNFORMATTED_VALUE',
      dateTimeRenderOption: 'SERIAL_NUMBER',
    })
  })

  it('stops at a sheet over the limits, before it asks for every row', async () => {
    const rowCount = 100_000
    const long = 'a'.repeat(MOST_CELL_CHARACTERS)
    const { fetch, result } = read([
      { title: 'Tunes', rowCount, values: Array.from({ length: 500 }, () => [long]) },
    ])
    expect(await result).toEqual({ kind: 'too_large' })
    const askedRows = fetch.mock.calls.flatMap(([, init]) => {
      if (!init?.body) return []
      const { dataFilters } = JSON.parse(String(init.body)) as {
        dataFilters: { gridRange: { endRowIndex?: number } }[]
      }
      return dataFilters.map(({ gridRange }) => gridRange.endRowIndex ?? Infinity)
    })
    expect(Math.max(...askedRows)).toBeLessThan(rowCount)
  })

  it('reads the filled rows of a grid with more cells than the limit', async () => {
    const values = Array.from({ length: 30_001 }, (): string[] => [])
    values[0] = ['Title']
    values[12_000] = ['Lost Girl']
    values[30_000] = ['Sally Ann']
    const { result } = read([
      { title: 'Tunes', rowCount: 60_000, values },
      { title: 'More', values: [['Cluck Old Hen']] },
    ])
    expect(await result).toMatchObject({
      workbook: {
        tabs: [
          { name: 'Tunes', rows: [['Title'], ['Lost Girl'], ['Sally Ann']] },
          { name: 'More', rows: [['Cluck Old Hen']] },
        ],
      },
    })
  })

  it.each([
    ['Chromium', 'TimeoutError'],
    ['WebKit', 'AbortError'],
  ])('gives up on a request that takes too long, as %s reports it', async (_, name) => {
    const tooLong = AbortSignal.abort(new DOMException('Too long', name))
    vi.spyOn(AbortSignal, 'timeout').mockReturnValue(tooLong)
    vi.stubGlobal('fetch', async (_: string, init: RequestInit) => {
      init.signal?.throwIfAborted()
      return new Response('{}')
    })
    const signal = new AbortController().signal
    expect(await readSheet('id', 'a-token', signal)).toEqual({
      kind: 'unavailable',
      cause: 'timed_out',
    })
  })

  it('says that the person left when they end a request', async () => {
    const stop = new AbortController()
    vi.stubGlobal('fetch', async (_: string, init: RequestInit) => {
      stop.abort()
      init.signal?.throwIfAborted()
      return new Response('{}')
    })
    expect(await readSheet('id', 'a-token', stop.signal)).toEqual({ kind: 'cancelled' })
  })

  it.each<[string, FakeTab[], number | undefined, string, string?]>([
    ['no text', [{ title: 'Tunes', values: [[' ', '-']] }], undefined, 'no_tunes'],
    [
      'a text that is too long',
      [{ title: 'Tunes', values: [['a'.repeat(MOST_CELL_CHARACTERS + 1)]] }],
      undefined,
      'too_large',
    ],
    ['an access that ended', [], 401, 'refused'],
    ['no access', [], 403, 'refused'],
    ['a sheet that Google does not show', [], 404, 'refused'],
    ['too many requests', [], 429, 'unavailable'],
    ['a server error', [], 500, 'unavailable'],
    ['a server that was too slow', [], 504, 'unavailable', 'timed_out'],
  ])('%s gives the reason', async (_, tabs, status, kind, cause) => {
    expect(await read(tabs, status).result).toEqual({ kind, cause })
  })
})
