import { afterEach, describe, expect, it, vi } from 'vitest'
import { fakeSheetsFetch, type FakeTab } from '../../../test/fakeGoogle'
import { MOST_CELL_CHARACTERS } from '../readLimits'
import { readSheet } from './googleSheets'

afterEach(() => vi.unstubAllGlobals())

function read(tabs: readonly FakeTab[], status?: number) {
  const fetch = fakeSheetsFetch(tabs, status)
  vi.stubGlobal('fetch', fetch)
  return { fetch, result: readSheet('sheet/id', 'a-token', new AbortController().signal) }
}

describe('readSheet', () => {
  it('reads the visible tabs of cells as a workbook of texts', async () => {
    const { result } = read([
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
      { title: 'Empty' },
    ])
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

  it.each<[string, FakeTab[], number | undefined, string]>([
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
  ])('%s gives the reason', async (_, tabs, status, kind) => {
    expect(await read(tabs, status).result).toEqual({ kind })
  })
})
