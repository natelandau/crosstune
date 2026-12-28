import { useState } from 'react'
import { page } from 'vitest/browser'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { SHEETS_API_ORIGIN } from '../../../config'
import { openTestDb } from '../../../test/db'
import { fakeGoogle, fakeSheetsFetch, type FakeTab } from '../../../test/fakeGoogle'
import { importSheet, mountImport } from '../../../test/importSheet'
import { dataProviders } from '../../../test/providers'
import { renderWithProviders } from '../../../test/render'
import { BACK, CANCEL, CONTINUE } from '../../../ui/confirmCopy'
import { allowPopups, unavailableNow } from '../../links/findRecordingsCopy'
import { TRY_AGAIN } from '../../recordings/export/exportCopy'
import { ImportSheet } from '../ImportSheet'
import {
  CHOOSE_A_TAB,
  COLUMNS,
  CONTINUE_WITH_GOOGLE,
  DISCARD_IMPORT_TITLE,
  GOOGLE_SHEETS,
  IMPORT_TUNES,
  REVIEW,
  SHEET_ACCESS_REFUSED,
  SHEET_TOO_LARGE,
} from '../importCopy'
import { MOST_CELL_CHARACTERS } from '../readLimits'

const { button, dialog, pageNamed, retitle } = importSheet
const TUNES: FakeTab = {
  title: 'Tunes',
  values: [
    ['Title', 'Key'],
    ['Lost Girl', 'G'],
  ],
}

const row = () => dialog().getByRole('button', { name: new RegExp(`^${GOOGLE_SHEETS} `) })
const openPage = () => row().click()

function installGoogle(options?: Parameters<typeof fakeGoogle>[0]) {
  const google = fakeGoogle(options)
  window.google = google.apis.google
  window.gapi = google.apis.gapi
  return google
}

function answerSheets(tabs: readonly FakeTab[], status?: number) {
  const realFetch = window.fetch
  const sheets = fakeSheetsFetch(tabs, status)
  vi.stubGlobal('fetch', (input: RequestInfo | URL, init?: RequestInit) =>
    String(input).startsWith(SHEETS_API_ORIGIN) ? sheets(input, init) : realFetch(input, init),
  )
  return sheets
}

type Google = ReturnType<typeof installGoogle>

/** Opens Google's sign-in window from the page. */
async function signIn(google: Google) {
  await button(CONTINUE_WITH_GOOGLE).click()
  expect(google.requestAccessToken).toHaveBeenCalled()
  await expect.element(dialog()).not.toBeInTheDocument()
}

/** Signs in and gives access, to where the Picker is open. */
async function openPicker(google: Google) {
  await signIn(google)
  google.allow()
  await expect.poll(google.isPickerOpen).toBe(true)
}

beforeEach(async () => {
  await page.viewport(390, 844)
  for (const name of ['CLIENT_ID', 'PICKER_KEY', 'PROJECT_NUMBER']) {
    vi.stubEnv(`VITE_GOOGLE_${name}`, `test ${name}`)
  }
})
afterEach(() => {
  vi.unstubAllEnvs()
  vi.unstubAllGlobals()
  delete window.google
  delete window.gapi
})

it.each([
  ['a phone', 390, 'touch', COLUMNS],
  ['a large screen', 1280, 'pointer', REVIEW],
] as const)('a picked sheet opens the columns page on %s', async (_, width, density, title) => {
  await page.viewport(width, 900)
  const google = installGoogle()
  answerSheets([TUNES])
  const { onClosed } = mountImport({ axes: { density } })
  await openPage()
  await openPicker(google)
  await expect.element(dialog()).not.toBeInTheDocument()
  google.pick()
  await expect.element(pageNamed(title)).toBeVisible()
  await expect.element(dialog().getByRole('group', { name: title })).toHaveFocus()
  expect(onClosed).not.toHaveBeenCalled()
})

it('a sheet with several tabs asks which one', async () => {
  const google = installGoogle()
  answerSheets([TUNES, { ...TUNES, title: 'More' }])
  mountImport()
  await openPage()
  await openPicker(google)
  google.pick()
  await expect.element(pageNamed(CHOOSE_A_TAB)).toBeVisible()
})

it('asks for one sheet only, with no other permission of the account', async () => {
  const google = installGoogle()
  mountImport()
  await openPage()
  await openPicker(google)
  expect(google.config()).toMatchObject({
    client_id: 'test CLIENT_ID',
    scope: 'https://www.googleapis.com/auth/drive.file',
    include_granted_scopes: false,
  })
  // Without the project's number, Google gives no access to the sheet that is picked.
  expect(google.pickerSetup).toEqual({
    appId: 'test PROJECT_NUMBER',
    key: 'test PICKER_KEY',
    token: 'fake-access-token',
  })
})

it.each([CONTINUE_WITH_GOOGLE, BACK, CANCEL])(
  'a press of %s as the import leaves for Google changes nothing',
  async (name) => {
    const google = installGoogle()
    answerSheets([TUNES])
    const { onClosed } = mountImport()
    await openPage()
    await expect.element(button(CONTINUE_WITH_GOOGLE)).toBeEnabled()
    const signInButton = button(CONTINUE_WITH_GOOGLE).element() as HTMLElement
    const pressed = button(name).element() as HTMLElement
    // With no wait between them, as the import is on screen only a moment longer.
    signInButton.click()
    pressed.click()
    await expect.element(dialog()).not.toBeInTheDocument()
    google.allow()
    await expect.poll(google.isPickerOpen).toBe(true)
    google.pick()
    await expect.element(pageNamed(COLUMNS)).toBeVisible()
    expect(google.requestAccessToken).toHaveBeenCalledTimes(1)
    expect(onClosed).not.toHaveBeenCalled()
  },
)

it('a question on screen is answered before the list of sheets opens', async () => {
  const google = installGoogle()
  const { onClosed } = mountImport()
  await importSheet.openPaste()
  await importSheet.pasteField().fill('Lost Girl')
  await button(BACK).click()
  await openPage()
  await signIn(google)
  window.dispatchEvent(new Event('focus'))
  await button(CANCEL).click()
  const question = page.getByRole('alertdialog', { name: DISCARD_IMPORT_TITLE })
  await expect.element(question).toBeVisible()
  google.allow()
  await importSheet.discardReview()
  await expect.poll(() => onClosed).toHaveBeenCalledOnce()
  expect(google.isPickerOpen()).toBe(false)
})

it.each<[string, (google: Google) => Promise<void> | void]>([
  ['the sign-in window', (google) => google.fail('popup_closed')],
  [
    'the list of sheets',
    async (google) => {
      google.allow()
      await expect.poll(google.isPickerOpen).toBe(true)
      google.cancelPicker()
    },
  ],
])('cancel at Google returns with no error, from %s', async (_, cancel) => {
  const google = installGoogle()
  mountImport()
  await openPage()
  await signIn(google)
  await cancel(google)
  await expect.element(pageNamed(GOOGLE_SHEETS)).toBeVisible()
  await expect.element(dialog().getByRole('alert')).not.toBeInTheDocument()
  await expect.element(button(CONTINUE_WITH_GOOGLE)).toBeEnabled()
})

it.each<[string, (google: Google) => void, string]>([
  ['refused', (google) => google.answer({ error: 'access_denied' }), SHEET_ACCESS_REFUSED],
  [
    'given without the sheets',
    (google) => google.answer({ access_token: 'token', scope: 'email' }),
    SHEET_ACCESS_REFUSED,
  ],
  ['blocked', (google) => google.fail('popup_failed_to_open'), allowPopups('Google')],
])('says why when access is %s', async (_, answer, text) => {
  const google = installGoogle()
  mountImport()
  await openPage()
  await signIn(google)
  answer(google)
  await expect.element(dialog().getByText(text)).toBeVisible()
})

it('says why when the sheet cannot be read, and the next try can work', async () => {
  const google = installGoogle()
  answerSheets([{ title: 'Tunes', values: [['a'.repeat(MOST_CELL_CHARACTERS + 1)]] }])
  mountImport()
  await openPage()
  await openPicker(google)
  google.pick()
  await expect.element(dialog().getByText(SHEET_TOO_LARGE)).toBeVisible()
  answerSheets([TUNES])
  await openPicker(google)
  google.pick()
  await expect.element(pageNamed(COLUMNS)).toBeVisible()
})

it('a person who returns with the sign-in window open can try again', async () => {
  const google = installGoogle()
  mountImport()
  await openPage()
  await signIn(google)
  const late = google.config()!
  window.dispatchEvent(new Event('focus'))
  await expect.element(pageNamed(GOOGLE_SHEETS)).toBeVisible()
  await button(CONTINUE_WITH_GOOGLE).click()
  await expect.poll(() => google.requestAccessToken).toHaveBeenCalledTimes(2)
  late.error_callback({ type: 'popup_closed' })
  google.allow()
  await expect.poll(google.isPickerOpen).toBe(true)
  await expect.element(dialog()).not.toBeInTheDocument()
})

describe('a person who leaves', () => {
  it('while the sheet is read stays where they went', async () => {
    const google = installGoogle()
    let release = () => {}
    const sheets = fakeSheetsFetch([TUNES])
    vi.stubGlobal('fetch', async (input: RequestInfo | URL, init?: RequestInit) => {
      await new Promise<void>((resolve) => (release = resolve))
      return sheets(input, init)
    })
    mountImport()
    await openPage()
    await openPicker(google)
    google.pick()
    await button(BACK).click()
    await expect.element(pageNamed(IMPORT_TUNES)).toBeVisible()
    release()
    await openPage()
    await expect.element(pageNamed(GOOGLE_SHEETS)).toBeVisible()
    await expect.element(button(CONTINUE_WITH_GOOGLE)).toBeEnabled()
    expect(sheets.mock.calls.length).toBeLessThan(2)
  })

  it('the whole import closes the list of sheets', async () => {
    const google = installGoogle()
    const { unmount } = mountImport()
    await openPage()
    await openPicker(google)
    await expect.element(page.getByText('Fake Google Picker')).toBeVisible()
    await unmount()
    await expect.element(page.getByText('Fake Google Picker')).not.toBeInTheDocument()
  })
})

it('gives the focus back to what opened the import', async () => {
  const google = installGoogle()
  const Data = dataProviders({ db: openTestDb() })
  function Screen() {
    const [isOpen, setIsOpen] = useState(false)
    return (
      <Data>
        <button type="button" onClick={() => setIsOpen(true)}>
          Open
        </button>
        <ImportSheet open={isOpen} entry="settings" onClosed={() => setIsOpen(false)} />
      </Data>
    )
  }
  renderWithProviders(<Screen />)
  const opener = page.getByRole('button', { name: 'Open', exact: true })
  await opener.click()
  await openPage()
  await openPicker(google)
  google.cancelPicker()
  await button(CANCEL).click()
  await expect.element(opener).toHaveFocus()
})

it('asks before another sheet replaces a review with edits', async () => {
  const google = installGoogle()
  answerSheets([TUNES])
  mountImport()
  await openPage()
  await openPicker(google)
  google.pick()
  await expect.element(pageNamed(COLUMNS)).toBeVisible()
  await button(CONTINUE).click()
  await retitle('Lost Girl', 'Lost Girls')
  await button(BACK).click()
  await expect.element(pageNamed(COLUMNS)).toBeVisible()
  await button(BACK).click()
  await openPicker(google)
  google.pick()
  await importSheet.discardReview()
  await expect.element(pageNamed(COLUMNS)).toBeVisible()
  await button(CONTINUE).click()
  await expect.element(dialog().getByText('Lost Girl', { exact: true })).toBeVisible()
})

it('a Picker that does not load offers Try Again', async () => {
  const google = installGoogle({ pickerLoads: false })
  mountImport()
  await openPage()
  await expect.element(dialog().getByText(unavailableNow(GOOGLE_SHEETS))).toBeVisible()
  google.letPickerLoad()
  await button(TRY_AGAIN).click()
  await signIn(google)
})

it('with a setting missing, Google Sheets cannot be chosen', async () => {
  vi.stubEnv('VITE_GOOGLE_PICKER_KEY', '')
  mountImport()
  await expect.element(row()).toBeDisabled()
})
