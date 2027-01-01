import { page, userEvent } from 'vitest/browser'
import { expect, it, onTestFinished, vi } from 'vitest'
import { linkRecordings } from '../../commands/recordings'
import { deleteTune } from '../../commands/tunes'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalTune } from '../../db/types'
import {
  closeRecordingName,
  downloadingName,
  downloadName,
  LOCKED,
  PLAY,
  playName,
  retryName,
} from '../recordings/recordingNames'
import type * as images from '../scans/prepareImage'
import { prepareImage, UndecodableImageError } from '../scans/prepareImage'
import {
  ADD_SCANS,
  CHOOSE_SCAN_FILES,
  openScanName,
  unreadableFilesMessage,
} from '../scans/scanCopy'
import { facetLabel } from '../catalog/filters'
import { addToList, createList } from '../../commands/lists'
import { deleteTunesCopy, deleteTuneTitle } from './deleteTuneMessage'
import {
  ADD_LYRICS,
  ADD_SCAN,
  ADDING_SCAN,
  EDIT_ALL_DETAILS,
  EDIT_TUNE,
  LYRICS_SECTION,
  NOTES_SECTION,
  OPEN_LYRICS,
  RECORDINGS_SECTION,
  SCANS_SECTION,
} from './tuneScreenCopy'
import { NOTES_SAVE_HINT, WRITE_A_NOTE } from '../../ui/form/NotesField'
import { ADD_DETAIL, attributeRowName, DETAILS_SECTION, LISTS_GROUP } from './attributeCopy'
import { DETAIL_LABELS } from './detailFields'
import { addedDay, countRecordings } from '../../text/format'
import { DATE_ADDED } from '../../ui/attributes/attributesCopy'
import { DONE } from '../../ui/confirmCopy'
import { lyricsTitle } from '../lyrics/lyricsCopy'
import { openTestDb } from '../../test/db'
import { holdSettingsRead } from '../../test/holdSettingsRead'
import {
  entitlementRow,
  oldestRecordings,
  linkRow,
  recordingFile,
  jpegBlob,
  recordingRow,
  tuneRow,
  userTuneRow,
  userSettingsRow,
} from '../../test/rows'
import { fakePlaybackEngine, fakePlayer, testSession } from '../../test/providers'
import { settingsId } from '../../commands/settings'
import { PREMIUM_RECORDINGS_TITLE } from '../plan/planCopy'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { TUNE } from './tunePageCopy'
import { EDIT_TUNE_TITLE, SAVE_TUNE, TUNE_TITLE_LABEL } from './tuneFormCopy'
import { PRACTICE } from './tuneActionsCopy'
import { PLAY as TRANSPORT_PLAY } from '../player/transportCopy'
import { ADD_TO_LIST } from '../lists/listPickerCopy'
import {
  ADD_RECORDING,
  SEARCH_ONLINE,
  FIRST_RECORDING_TITLE,
  PASTE_LINK,
  RECORD,
  REMOVE,
} from './tuneMediaCopy'
import {
  LINK_RECORDING_ITEM,
  LINK_RECORDING_TITLE,
  linkRecordingName,
  RECORDING_NOT_LINKED,
} from './linkRecordingCopy'
import { SEARCH_NEEDS_CONNECTION } from '../links/findRecordingsCopy'
import { destination } from '../../layout/destinations'
import { recordingPage } from '../../test/practice'
import { renderApp } from '../../test/renderApp'
import { DELETE } from '../../ui/Confirm'
import { swipeLeft } from '../../test/gestures'
import type { TuneFormLauncher } from './formLauncher'
import { EDIT_TITLE } from '../../ui/RenamableTitle'

// A passthrough a test can hold once; every other test reads its files for real.
vi.mock('../scans/prepareImage', async (original) => {
  const actual = await original<typeof images>()
  return { ...actual, prepareImage: vi.fn(actual.prepareImage) }
})

vi.mock('../../commands/recordings', { spy: true })

const PHONE = { width: 390, height: 844 }
const WIDE = { width: 1280, height: 800 }
/** Split: the list beside a narrower detail column than wide gives. */
const SPLIT = { width: 800, height: 800 }

const CATALOG = destination('catalog')

async function seedTune(
  db: CrosstuneDb,
  id: string,
  title: string,
  extra: Partial<LocalTune> = {},
) {
  await db.tunes.put(tuneRow(id, title, extra))
  await db.user_tunes.put(userTuneRow(`u-${id}`, id))
}

const tunePage = () => page.getByRole('main', { name: TUNE })
const pageTitle = () => tunePage().getByRole('heading', { level: 1 })
const path = (router: { state: { location: { pathname: string } } }) => () =>
  router.state.location.pathname

const barButtons = () =>
  [...tunePage().element().querySelectorAll<HTMLElement>('[data-pane-bar] button')].map(
    (button) => button.getAttribute('aria-label') ?? button.textContent,
  )

it('the phone toolbar holds only More', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  await expect.element(tunePage().getByRole('button', { name: MORE_ACTIONS })).toBeVisible()
  await expect.poll(barButtons).toEqual([MORE_ACTIONS])
  expect(tunePage().getByRole('button', { name: EDIT_TUNE, exact: true }).elements()).toHaveLength(
    0,
  )
})

it.each([
  ['split', SPLIT],
  ['wide', WIDE],
] as const)('%s offers More in the page, not the toolbar', async (_, frame) => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  await renderApp({ path: '/catalog/t1', db, frame })
  const more = tunePage().getByRole('button', { name: MORE_ACTIONS })
  await expect.element(more).toBeVisible()
  await expect.poll(barButtons).toEqual([])
  await expect.element(pageTitle()).toHaveTextContent('Cluck Old Hen')
  expect(tunePage().getByRole('button', { name: EDIT_TUNE, exact: true }).elements()).toHaveLength(
    0,
  )
})

it('More offers Edit all details', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  const launcher = { open: vi.fn<TuneFormLauncher['open']>() }
  await renderApp({ path: '/catalog/t1', db, frame: PHONE, launcher })
  await tunePage().getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: EDIT_ALL_DETAILS }).click()
  await expect.poll(() => launcher.open.mock.calls).toEqual([[{ tuneId: 't1' }]])
})

it('on touch, More offers Edit All Details and a tap on the title renames it', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  const launcher = { open: vi.fn<TuneFormLauncher['open']>() }
  await renderApp({ path: '/catalog/t1', db, frame: PHONE, density: 'touch', launcher })
  await expect.element(pageTitle()).toHaveTextContent('Cluck Old Hen')
  expect(
    tunePage()
      .getByRole('button', { name: `${EDIT_TITLE} Cluck Old Hen` })
      .query(),
  ).toBeNull()
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: EDIT_ALL_DETAILS }).click()
  await expect.poll(() => launcher.open.mock.calls).toEqual([[{ tuneId: 't1' }]])
  await expect.element(page.getByRole('menu')).not.toBeInTheDocument()
  await pageTitle().click()
  await expect.element(page.getByRole('textbox', { name: TUNE_TITLE_LABEL })).toHaveFocus()
})

it('a new tune shows the start card, no action button row, and no empty-state blocks', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  await expect.element(tunePage().getByText(FIRST_RECORDING_TITLE, { exact: true })).toBeVisible()
  // The card is the way on; with nothing to play there is no action button row at all.
  for (const name of [RECORD, LINK_RECORDING_ITEM, PASTE_LINK, SEARCH_ONLINE]) {
    await expect.element(tunePage().getByRole('button', { name, exact: true })).toBeVisible()
  }
  for (const name of [TRANSPORT_PLAY, PRACTICE]) {
    expect(tunePage().getByRole('button', { name, exact: true }).query()).toBeNull()
  }
  await expect
    .element(tunePage().getByRole('textbox', { name: NOTES_SECTION }))
    .toHaveAttribute('placeholder', WRITE_A_NOTE)
  // A heading shows only over content: every empty part waits as a card or an add button.
  // Details always holds the status.
  await expect.poll(headings).toEqual([NOTES_SECTION, DETAILS_SECTION])
  for (const name of [ADD_SCAN, ADD_LYRICS, ADD_DETAIL, ADD_TO_LIST]) {
    await expect.element(tunePage().getByRole('button', { name })).toBeVisible()
  }
  for (const gone of ['No recordings yet', 'No scans yet', 'No notes yet']) {
    expect(tunePage().getByText(gone).elements()).toHaveLength(0)
  }
})

it('the start card gives way to the Recordings section and its add control with the first link', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  const card = tunePage().getByText(FIRST_RECORDING_TITLE, { exact: true })
  await expect.element(card).toBeVisible()
  expect(tunePage().getByRole('button', { name: ADD_RECORDING }).query()).toBeNull()

  await db.recording_links.put(linkRow('l1', 't1', { title: 'Henry Reed' }))
  await expect.element(card).not.toBeInTheDocument()
  const recordings = tunePage().getByRole('region', { name: RECORDINGS_SECTION })
  await expect.element(recordings.getByRole('button', { name: ADD_RECORDING })).toBeVisible()
})

it('links a recording from the start card', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  await db.recordings.put(recordingRow('loose', { label: 'Porch jam' }))
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  await tunePage().getByRole('button', { name: LINK_RECORDING_ITEM, exact: true }).click()
  const dialog = page.getByRole('dialog', { name: LINK_RECORDING_TITLE })
  await dialog
    .getByRole('row', { name: new RegExp(`^${linkRecordingName('Porch jam')}(,|$)`) })
    .getByText('Porch jam', { exact: true })
    .click()
  await expect.poll(async () => (await db.recordings.get('loose'))?.tune_id).toBe('t1')
  await dialog.getByRole('button', { name: DONE, exact: true }).click()
  const recordings = tunePage().getByRole('region', { name: RECORDINGS_SECTION })
  await expect.element(recordings.getByText('Porch jam')).toBeVisible()
  // The start card is gone, so focus lands on the Recordings add control.
  await expect.element(recordings.getByRole('button', { name: ADD_RECORDING })).toHaveFocus()
})

it.each([
  { visit: 'nothing was linked', linkThenUndo: false },
  { visit: 'a link was undone', linkThenUndo: true },
])('returns focus to Link Recording… when $visit', async ({ linkThenUndo }) => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  await db.recordings.put(recordingRow('loose', { label: 'Porch jam' }))
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  const opener = tunePage().getByRole('button', { name: LINK_RECORDING_ITEM, exact: true })
  await opener.click()
  const dialog = page.getByRole('dialog', { name: LINK_RECORDING_TITLE })
  if (linkThenUndo) {
    const porchJam = () => dialog.getByRole('row', { name: /Porch jam/ }).getByText('Porch jam')
    await porchJam().click()
    await expect.poll(async () => (await db.recordings.get('loose'))?.tune_id).toBe('t1')
    await expect.element(opener).not.toBeInTheDocument()
    await porchJam().click()
    await expect.poll(async () => (await db.recordings.get('loose'))?.tune_id).toBeNull()
    await expect.element(opener).toBeInTheDocument()
  }
  await dialog.getByRole('button', { name: DONE, exact: true }).click()
  await expect.element(opener).toHaveFocus()
})

it('says on the tune page when a recording picked before Done could not be linked', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  await db.recordings.put(recordingRow('loose', { label: 'Porch jam' }))
  let refuse = () => {}
  vi.mocked(linkRecordings).mockImplementationOnce(
    () =>
      new Promise((_, reject) => {
        refuse = () => reject(new Error('Disk full'))
      }),
  )
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  await tunePage().getByRole('button', { name: LINK_RECORDING_ITEM, exact: true }).click()
  const dialog = page.getByRole('dialog', { name: LINK_RECORDING_TITLE })
  await dialog
    .getByRole('row', { name: /Porch jam/ })
    .getByText('Porch jam')
    .click()
  await dialog.getByRole('button', { name: DONE, exact: true }).click()
  await expect.element(dialog).not.toBeInTheDocument()
  refuse()
  await expect.element(tunePage().getByRole('alert')).toHaveTextContent(RECORDING_NOT_LINKED)
})

it('the add menu opens Link Recording…', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  await db.recording_links.put(linkRow('l1', 't1', { title: 'Henry Reed' }))
  await renderApp({ path: '/catalog/t1', db, frame: WIDE })
  await tunePage().getByRole('button', { name: ADD_RECORDING }).click()
  await page.getByRole('menuitem', { name: LINK_RECORDING_ITEM }).click()
  await expect.element(page.getByRole('dialog', { name: LINK_RECORDING_TITLE })).toBeVisible()
})

it('Search Online refuses on tap while offline and clears once back online', async () => {
  const onLine = vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
  onTestFinished(() => onLine.mockRestore())
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  await tunePage().getByRole('button', { name: SEARCH_ONLINE, exact: true }).click()
  await expect.element(tunePage().getByText(SEARCH_NEEDS_CONNECTION)).toBeVisible()
  expect(page.getByRole('dialog').query()).toBeNull()

  onLine.mockReturnValue(true)
  window.dispatchEvent(new Event('online'))
  await expect.element(tunePage().getByText(SEARCH_NEEDS_CONNECTION)).not.toBeInTheDocument()
})

it('keeps Add to list reachable on a tune in no list, with no Lists heading', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  await renderApp({ path: '/catalog/t1', db, frame: WIDE })
  await expect.element(tunePage().getByRole('button', { name: ADD_TO_LIST })).toBeVisible()
  expect(tunePage().getByRole('region', { name: LISTS_GROUP }).query()).toBeNull()
  await tunePage().getByRole('button', { name: MORE_ACTIONS }).click()
  await expect.element(page.getByRole('menuitem', { name: ADD_TO_LIST })).toBeVisible()
  await userEvent.keyboard('{Escape}')
})

it('says why a first scan was not added', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  await expect.element(tunePage().getByRole('button', { name: ADD_SCAN })).toBeVisible()
  await userEvent.upload(
    page.getByLabelText(CHOOSE_SCAN_FILES),
    new File(['not an image'], 'notes.png', { type: 'image/png' }),
  )
  await expect
    .element(tunePage().getByRole('alert'))
    .toHaveTextContent(unreadableFilesMessage(['notes.png']))
  // Nothing was added, so Add Scan stays.
  await expect.element(tunePage().getByRole('button', { name: ADD_SCAN })).toBeVisible()
})

it.each([
  {
    button: ADD_LYRICS,
    save: async () => {
      const form = page.getByRole('dialog', { name: EDIT_TUNE_TITLE })
      await form.getByRole('textbox', { name: LYRICS_SECTION }).fill('My old hen')
      await form.getByRole('button', { name: SAVE_TUNE, exact: true }).click()
    },
    replacement: () => tunePage().getByRole('button', { name: OPEN_LYRICS, exact: true }),
  },
  {
    button: ADD_SCAN,
    save: async () => {
      await userEvent.upload(
        page.getByLabelText(CHOOSE_SCAN_FILES),
        new File([await jpegBlob(60, 80)], 'sheet.jpg', { type: 'image/jpeg' }),
      )
    },
    // The scan just added, the only one.
    replacement: () =>
      tunePage()
        .getByRole('region', { name: SCANS_SECTION })
        .getByRole('button', { name: openScanName(0), exact: true }),
  },
])('a save from $button moves focus to what replaces the button', async (table) => {
  // Choosing a file goes around the native picker.
  const picked = vi.spyOn(HTMLInputElement.prototype, 'click').mockImplementation(() => {})
  onTestFinished(() => picked.mockRestore())
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  await tunePage().getByRole('button', { name: table.button }).click()
  await table.save()
  await expect.element(table.replacement()).toHaveFocus()
})

it('says a first scan is being added while it is read', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  let fail: (reason: unknown) => void = () => {}
  vi.mocked(prepareImage).mockImplementationOnce(
    () => new Promise((_, reject) => void (fail = reject)),
  )
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  const addScan = tunePage().getByRole('button', { name: ADD_SCAN })
  await expect.element(addScan).toBeVisible()
  // The live region is there, empty, before the add, so its text is announced as it arrives.
  const adding = tunePage().getByRole('status')
  await expect.element(adding).toBeInTheDocument()
  await expect.element(adding).toHaveTextContent('')
  const region = adding.element()
  await userEvent.upload(
    page.getByLabelText(CHOOSE_SCAN_FILES),
    new File(['held'], 'sheet.png', { type: 'image/png' }),
  )
  await expect.element(adding).toHaveTextContent(ADDING_SCAN)
  expect(adding.element()).toBe(region)
  fail(new UndecodableImageError('sheet.png', null))
  await expect.element(adding).toHaveTextContent('')
  await expect.element(tunePage().getByRole('button', { name: ADD_SCAN })).toBeVisible()
})

it('Add Lyrics opens the tune form at the lyrics', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  const launcher = { open: vi.fn<TuneFormLauncher['open']>() }
  await renderApp({ path: '/catalog/t1', db, frame: PHONE, launcher })
  await tunePage().getByRole('button', { name: ADD_LYRICS }).click()
  await expect.poll(() => launcher.open.mock.calls).toEqual([[{ tuneId: 't1', focus: 'lyrics' }]])
})

async function seedWithLyrics(db: CrosstuneDb, extra: Partial<LocalTune> = {}) {
  await db.tunes.put(
    tuneRow('t1', 'Cluck Old Hen', { lyrics: "My old hen\nShe won't lay", ...extra }),
  )
  await db.user_tunes.put(userTuneRow('u-t1', 't1', { notes: 'Lift the B part' }))
}

const headings = () =>
  tunePage()
    .getByRole('heading', { level: 2 })
    .elements()
    .map((heading) => heading.textContent)

it.each([
  ['phone', PHONE],
  ['wide', WIDE],
] as const)(
  'orders the sections on %s, ending with Details, Lists, and the day added',
  async (_, frame) => {
    const db = openTestDb()
    await seedWithLyrics(db, { composer_names: ['Kenny Baker'] })
    await db.recording_links.put(linkRow('l1', 't1', { title: 'Henry Reed' }))
    const listId = await createList(db, 'Tuesday jam')
    await addToList(db, listId, 'u-t1')
    await renderApp({ path: '/catalog/t1', db, frame })
    await expect
      .poll(headings)
      .toEqual([RECORDINGS_SECTION, LYRICS_SECTION, NOTES_SECTION, DETAILS_SECTION, LISTS_GROUP])
    const lists = tunePage().getByRole('region', { name: LISTS_GROUP })
    await expect.element(lists.getByRole('link')).toHaveTextContent('Tuesday jam')
    await expect.element(lists.getByRole('button', { name: ADD_TO_LIST })).toBeVisible()
    const added = tunePage().getByText(
      DATE_ADDED(addedDay((await db.tunes.get('t1'))!.created_at)),
      {
        exact: true,
      },
    )
    await expect.element(added).toBeVisible()
    // The date ends the page, after the lists.
    expect(
      lists.element().compareDocumentPosition(added.element()) & Node.DOCUMENT_POSITION_FOLLOWING,
    ).toBeTruthy()
    expect(added.element().nextElementSibling).toBeNull()
    await expect
      .element(tunePage().getByRole('textbox', { name: NOTES_SECTION }))
      .toHaveValue('Lift the B part')
    // Lyrics are set, so only Add Scan stands in for a section: no scans yet means no Scans and
    // Images section.
    await expect.element(tunePage().getByRole('button', { name: ADD_SCAN })).toBeVisible()
    expect(tunePage().getByRole('button', { name: ADD_LYRICS }).elements()).toHaveLength(0)
    expect(tunePage().getByRole('button', { name: ADD_SCANS }).elements()).toHaveLength(0)
  },
)

it('the Lyrics tile shows the opening lines and opens the reader', async () => {
  const db = openTestDb()
  await seedWithLyrics(db)
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  const tile = tunePage()
    .getByRole('region', { name: LYRICS_SECTION })
    .getByRole('button', { name: OPEN_LYRICS, exact: true })
  await expect.element(tile).toHaveTextContent("My old henShe won't lay")
  await tile.click()
  const reader = page.getByRole('dialog', { name: lyricsTitle('Cluck Old Hen') })
  await expect.element(reader.getByText('My old hen', { exact: true })).toBeVisible()
  await userEvent.keyboard('{Escape}')
  await expect.element(reader).not.toBeInTheDocument()
  await expect.element(tile).toHaveFocus()
})

it.each([
  ['phone', PHONE, true],
  ['wide', WIDE, false],
] as const)(
  'opens the lyrics reader with a zoom only where the list is hidden, on %s',
  async (_, frame, zooms) => {
    const db = openTestDb()
    await seedWithLyrics(db)
    await renderApp({ path: '/catalog/t1', db, frame })
    const original = document.startViewTransition.bind(document)
    const started = vi.fn(original)
    document.startViewTransition = started as typeof document.startViewTransition
    onTestFinished(() => {
      document.startViewTransition = original
    })
    await tunePage().getByRole('button', { name: OPEN_LYRICS, exact: true }).click()
    await expect
      .element(page.getByRole('dialog', { name: lyricsTitle('Cluck Old Hen') }))
      .toBeVisible()
    expect(started.mock.calls.length > 0).toBe(zooms)
  },
)

it('notes say they save as typed while edited, and Done ends editing', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  const notes = tunePage().getByRole('textbox', { name: NOTES_SECTION })
  const hint = tunePage().getByText(NOTES_SAVE_HINT, { exact: true })
  const done = tunePage().getByRole('button', { name: DONE, exact: true })
  await expect.element(notes).toBeVisible()
  expect(hint.query()).toBeNull()
  await notes.click()
  await expect.element(hint).toBeVisible()
  await userEvent.keyboard('Long bow')
  // Tabbing to Done keeps the line, so a keyboard can reach it.
  await userEvent.tab()
  await expect.element(done).toHaveFocus()
  await expect.element(hint).toBeVisible()
  await notes.click()
  await done.click()
  await expect.element(notes).not.toHaveFocus()
  await expect.element(hint).not.toBeInTheDocument()
  await expect.poll(async () => (await db.user_tunes.get('u-t1'))?.notes).toBe('Long bow')
})

it('notes save to the live copy of the tune beside a deleted one', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  await db.user_tunes.put(userTuneRow('u-t0', 't1', { deleted_at: '2026-02-01T00:00:00.000Z' }))
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  const notes = tunePage().getByRole('textbox', { name: NOTES_SECTION })
  await notes.click()
  await userEvent.keyboard('Long bow')
  await expect.poll(async () => (await db.user_tunes.get('u-t1'))?.notes).toBe('Long bow')
})

it('notes save as typed and report once on blur', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  const analytics = recordingAnalytics()
  await renderApp({
    path: '/catalog/t1',
    db,
    frame: PHONE,
    wrap: (app) => <AnalyticsProvider client={analytics}>{app}</AnalyticsProvider>,
  })
  const notes = tunePage().getByRole('textbox', { name: NOTES_SECTION })
  const elsewhere = tunePage().getByRole('heading', { name: NOTES_SECTION })
  await notes.click()
  await userEvent.keyboard('Long bow')
  await expect.poll(async () => (await db.user_tunes.get('u-t1'))?.notes).toBe('Long bow')
  await userEvent.keyboard(' on the B')
  await expect.poll(async () => (await db.user_tunes.get('u-t1'))?.notes).toBe('Long bow on the B')
  const edits = () => analytics.sends().filter((send) => send.name === 'tune_edited')
  expect(edits()).toEqual([])
  await userEvent.click(elsewhere)
  await expect.element(notes).not.toHaveFocus()
  await expect
    .poll(edits)
    .toEqual([{ name: 'tune_edited', props: { fields_changed: ['notes'], tune_id: 't1' } }])
  // Focusing and leaving with nothing changed reports nothing.
  await notes.click()
  await userEvent.click(elsewhere)
  await expect.element(notes).not.toHaveFocus()
  expect(edits()).toHaveLength(1)
})

it('notes typed and left by leaving the page report once', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  const analytics = recordingAnalytics()
  await renderApp({
    path: '/catalog/t1',
    db,
    frame: PHONE,
    wrap: (app) => <AnalyticsProvider client={analytics}>{app}</AnalyticsProvider>,
  })
  const notes = tunePage().getByRole('textbox', { name: NOTES_SECTION })
  await notes.click()
  await userEvent.keyboard('Long bow')
  await expect.poll(async () => (await db.user_tunes.get('u-t1'))?.notes).toBe('Long bow')
  await expect.element(notes).toHaveFocus()
  // Back is a link, so pressing it from the keyboard leaves while the field keeps focus.
  ;(
    tunePage().getByRole('link', { name: CATALOG.label, exact: true }).element() as HTMLElement
  ).click()
  await expect.element(page.getByRole('main', { name: CATALOG.label })).toBeVisible()
  await expect
    .poll(() => analytics.sends().filter((send) => send.name === 'tune_edited'))
    .toEqual([{ name: 'tune_edited', props: { fields_changed: ['notes'], tune_id: 't1' } }])
})

it('asks before a delete and goes back to the parent once it lands', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Forked Deer')
  const { router } = await renderApp({ path: '/catalog', db, frame: PHONE })
  await page.getByRole('row', { name: /Forked Deer/ }).click()
  await expect.element(pageTitle()).toHaveTextContent('Forked Deer')
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: DELETE }).click()
  const dialog = page.getByRole('alertdialog', { name: deleteTuneTitle('Forked Deer') })
  await expect.element(dialog).toHaveTextContent(deleteTunesCopy(1, []).message)
  await dialog.getByRole('button', { name: DELETE }).click()
  await expect.poll(path(router)).toBe(CATALOG.root)
  // Back, not a replace, so history holds the catalog once and no entry for the gone tune.
  expect(router.state.historyAction).toBe('POP')
  await expect.poll(async () => (await db.tunes.get('t1'))?.deleted_at).toBeTruthy()
})

it('leaves for the parent without an error when the tune is deleted elsewhere', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Angeline the Baker')
  const { router } = await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  await expect.element(pageTitle()).toHaveTextContent('Angeline the Baker')
  await deleteTune(db, 't1', { deleteRecordings: false })
  await expect.poll(path(router)).toBe(CATALOG.root)
  await expect
    .element(
      page
        .getByRole('region', { name: CATALOG.label })
        .or(page.getByRole('main', { name: CATALOG.label })),
    )
    .toBeVisible()
  expect(page.getByRole('alert').elements()).toHaveLength(0)
})

it("plays a recording from its row's play control", async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Old Joe Clark')
  await db.recordings.put(recordingRow('r1', { tune_id: 't1', label: 'Fast recording' }))
  await db.recording_files.put(
    recordingFile('r1', { blob: new Blob(['x'], { type: 'audio/mp4' }) }),
  )
  // The fake engine plays the seeded blob, which a real audio element cannot decode: a source
  // that fails to load stops the tune's queue and closes the player.
  await renderApp({ path: '/catalog/t1', db, frame: PHONE, playbackEngine: fakePlaybackEngine() })
  const row = tunePage().getByRole('row', { name: /^Fast recording/ })
  await row.getByRole('button', { name: playName('Fast recording'), exact: true }).click()
  await expect
    .element(row.getByRole('button', { name: closeRecordingName('Fast recording'), exact: true }))
    .toBeVisible()
})

it('names no tuning in Details until the instruments are read', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cold Frosty Morning', {
    tunings: { five_string_banjo: { tuning: 'Sawmill (gDGCD)' } },
  })
  const instruments = ['violin', 'five_string_banjo'] as const
  await db.user_settings.put(
    userSettingsRow(settingsId(testSession.userId), { instruments: [...instruments] }),
  )
  const releaseSettings = holdSettingsRead(db)
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  await expect.element(pageTitle()).toBeVisible()
  await expect.element(tunePage().getByText(/Banjo/)).not.toBeInTheDocument()
  releaseSettings()
  const label = facetLabel('tuning:five_string_banjo', new Set(instruments))
  await expect.element(tunePage().getByText(label, { exact: true }).first()).toBeVisible()
})

it('shows the key and tunings of each recording and link, also while one plays', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Old Joe Clark')
  await db.user_settings.put(
    userSettingsRow(settingsId(testSession.userId), { instruments: ['violin'] }),
  )
  const recordings = [
    recordingRow('r1', {
      tune_id: 't1',
      label: 'Keyed take',
      duration_ms: 3000,
      key: 'F#',
      mode: 'minor',
      tunings: { violin: { tuning: 'Standard (GDAE)' } },
    }),
    recordingRow('r2', { tune_id: 't1', label: 'Bare take', duration_ms: 3000, position: 1 }),
  ]
  for (const recording of recordings) {
    await db.recordings.put(recording)
    await db.recording_files.put(
      recordingFile(recording.id, {
        blob: new Blob(['x'], { type: 'audio/mp4' }),
        local_duration_ms: 3000,
      }),
    )
  }
  await db.recording_links.put(
    linkRow('l1', 't1', {
      title: 'Keyed link',
      key: 'A',
      tunings: { violin: { tuning: 'GDAD' } },
    }),
  )
  await db.recording_links.put(
    linkRow('l2', 't1', {
      title: 'Banjo link',
      key: 'D',
      tunings: { five_string_banjo: { tuning: 'Open G (gDGBD)' } },
      position: 1,
    }),
  )
  await renderApp({ path: '/catalog/t1', db, frame: PHONE, playbackEngine: fakePlaybackEngine() })
  const row = (title: string) => tunePage().getByRole('row', { name: new RegExp(title) })

  await expect
    .element(row('Keyed take'))
    .toHaveAccessibleName(/, Key F sharp minor, Standard \(GDAE\)$/)
  await expect.element(row('Keyed take')).toHaveTextContent('Standard (GDAE)')
  await expect.element(row('Keyed link')).toHaveAccessibleName(/Keyed link, Key A, GDAD, /)
  await expect.element(row('Keyed link')).toHaveTextContent('GDAD')
  await expect.element(row('Banjo link')).toHaveAccessibleName(/Banjo link, Key D, /)
  await expect.element(row('Banjo link')).not.toHaveTextContent('Open G')
  await expect.element(row('Bare take')).toHaveAccessibleName(/^Bare take, 0:03 · [^,]+(, 2026)?$/)

  await row('Keyed take')
    .getByRole('button', { name: playName('Keyed take'), exact: true })
    .click()
  await expect
    .poll(() => row('Keyed take').element().textContent)
    .toMatch(/of 0:03.*F#m Standard \(GDAE\)/)
})

it.each([
  ['phone', PHONE, 'touch'],
  ['wide', WIDE, 'pointer'],
] as const)('puts the media glyph after the title on %s', async (_, frame, density) => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Old Joe Clark')
  await db.recordings.put(recordingRow('r1', { tune_id: 't1', label: 'Fast recording' }))
  await db.recording_files.put(
    recordingFile('r1', { blob: new Blob(['x'], { type: 'audio/mp4' }) }),
  )
  await db.recording_links.put(
    linkRow('l1', 't1', { title: 'Henry Reed', url: 'https://example.com/joy' }),
  )
  await renderApp({ path: '/catalog/t1', db, frame, density })
  const section = tunePage().getByRole('region', { name: RECORDINGS_SECTION })
  for (const title of ['Fast recording', 'Henry Reed']) {
    const row = section.getByRole('row', { name: new RegExp(title) })
    await expect.element(row).toBeVisible()
    const glyphFollowsTitle = () => {
      const glyph = row.element().querySelector('[data-media-glyph] [data-row-ring]')
      const titleText = row.element().querySelector('[data-row-title]')
      return (
        glyph !== null &&
        titleText !== null &&
        (titleText.compareDocumentPosition(glyph) & Node.DOCUMENT_POSITION_FOLLOWING) !== 0
      )
    }
    await expect.poll(glyphFollowsTitle).toBe(true)
  }
})

it('offers a download on a recording held only on the server', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Old Joe Clark')
  await db.recordings.put(
    recordingRow('r1', { tune_id: 't1', label: 'Fast recording', state: 'ready' }),
  )
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  const row = tunePage().getByRole('row', { name: /^Fast recording/ })
  await expect
    .element(row.getByRole('button', { name: downloadName('Fast recording'), exact: true }))
    .toBeVisible()
})

it('dims a recording held only on the server while offline', async () => {
  const onLine = vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
  onTestFinished(() => onLine.mockRestore())
  const db = openTestDb()
  await seedTune(db, 't1', 'Old Joe Clark')
  await db.recordings.put(
    recordingRow('r1', { tune_id: 't1', label: 'Fast recording', state: 'ready' }),
  )
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  const row = tunePage().getByRole('row', { name: /^Fast recording/ })
  await expect.element(row).toHaveAttribute('data-dimmed')
  await expect
    .element(row.getByRole('button', { name: downloadName('Fast recording'), exact: true }))
    .toBeVisible()
})

it('names a downloading recording as a status while it downloads', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Old Joe Clark')
  await db.recordings.put(
    recordingRow('r1', { tune_id: 't1', label: 'Fast recording', state: 'ready' }),
  )
  await db.recording_files.put(recordingFile('r1', { local_state: 'downloading' }))
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  const row = tunePage().getByRole('row', { name: /Fast recording/ })
  await expect.element(row).toBeVisible()
  await expect
    .element(row.getByRole('status', { name: downloadingName('Fast recording') }))
    .toBeInTheDocument()
})

it.each([
  ['phone', PHONE, 'touch'],
  ['wide', WIDE, 'pointer'],
] as const)(
  'shows Retry in place of the glyph on a stuck row on %s, and the row still opens its page',
  async (_, frame, density) => {
    const db = openTestDb()
    await seedTune(db, 't1', 'Old Joe Clark')
    await db.recordings.put(
      recordingRow('r1', { tune_id: 't1', label: 'Fast recording', server_seq: 1 }),
    )
    await db.recording_files.put(
      recordingFile('r1', {
        blob: new Blob(['x'], { type: 'audio/mp4' }),
        local_state: 'failed_upload',
      }),
    )
    const { router } = await renderApp({ path: '/catalog/t1', db, frame, density })
    const row = tunePage().getByRole('row', { name: /^Fast recording/ })
    await expect
      .element(row.getByRole('button', { name: retryName('upload', 'Fast recording') }))
      .toBeVisible()
    await expect.element(row.getByCss('[data-media-glyph]')).not.toBeInTheDocument()
    await expect.element(row.getByCss('[data-row-ring]')).not.toBeInTheDocument()
    await row.getByText('Fast recording', { exact: true }).click()
    await expect.element(recordingPage()).toBeVisible()
    await expect.poll(() => router.state.location.pathname).toBe('/catalog/t1/recordings/r1')
  },
)

it('keeps the rows of a tune with a recording that plays, and dims the sixth', async () => {
  const db = openTestDb()
  await db.entitlements.put(entitlementRow())
  await seedTune(db, 't1', 'Old Joe Clark')
  await db.recordings.bulkPut(oldestRecordings(4))
  for (const n of [5, 6]) {
    await db.recordings.put(
      recordingRow(`r${n}`, { tune_id: 't1', label: `Recording ${n}`, position: n }),
    )
    await db.recording_files.put(
      recordingFile(`r${n}`, { blob: new Blob(['x'], { type: 'audio/mp4' }) }),
    )
  }
  await renderApp({ path: '/catalog/t1', db, frame: PHONE, player: fakePlayer() })
  const section = tunePage().getByRole('region', { name: RECORDINGS_SECTION })
  await expect
    .element(section.getByRole('row', { name: /^Recording 6/ }))
    .toHaveAttribute('data-dimmed')
  await expect
    .element(section.getByRole('row', { name: /^Recording 5/ }))
    .not.toHaveAttribute('data-dimmed')
})

it("folds a tune's recordings into one line that opens to dimmed rows when none plays", async () => {
  const db = openTestDb()
  await db.entitlements.put(entitlementRow())
  await db.recordings.bulkPut(oldestRecordings())
  await seedTune(db, 't1', 'Old Joe Clark')
  for (const n of [1, 2, 3]) {
    await db.recordings.put(
      recordingRow(`r${n}`, { tune_id: 't1', label: `Recording ${n}`, position: n }),
    )
    await db.recording_files.put(
      recordingFile(`r${n}`, { blob: new Blob(['x'], { type: 'audio/mp4' }) }),
    )
  }
  await db.recording_links.put(
    linkRow('l1', 't1', {
      title: 'Henry Reed',
      provider: 'youtube',
      url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      provider_ref: 'dQw4w9WgXcQ',
    }),
  )
  const player = fakePlayer()
  const analytics = recordingAnalytics()
  await renderApp({
    path: '/catalog/t1',
    db,
    frame: PHONE,
    player,
    wrap: (app) => <AnalyticsProvider client={analytics}>{app}</AnalyticsProvider>,
  })
  const section = tunePage().getByRole('region', { name: RECORDINGS_SECTION })
  const line = section.getByRole('button', { name: countRecordings(3), exact: true })
  await expect.element(line).toHaveAttribute('aria-expanded', 'false')
  const recordingRows = section.getByRole('row', { name: /Recording \d/ })
  await expect.element(section.getByRole('row', { name: /Henry Reed/ })).toBeVisible()
  await expect.element(recordingRows).toHaveLength(0)

  await line.click()
  await expect.element(line).toHaveAttribute('aria-expanded', 'true')
  await expect.element(recordingRows).toHaveLength(3)
  for (const row of recordingRows.elements()) {
    await expect.element(row).toHaveAttribute('data-dimmed')
  }

  const gatedRow = section.getByRole('row', { name: /^Recording 1/ })
  await gatedRow.getByRole('button', { name: playName('Recording 1'), exact: true }).click()
  await expect
    .element(
      page
        .getByRole('dialog', { name: PREMIUM_RECORDINGS_TITLE })
        .getByRole('heading', { name: PREMIUM_RECORDINGS_TITLE }),
    )
    .toBeVisible()
  expect(player.play).not.toHaveBeenCalled()
  await expect
    .poll(() => analytics.sends().filter((send) => send.name === 'premium_offer_shown'))
    .toEqual([
      {
        name: 'premium_offer_shown',
        props: { reason: 'recordings', action: 'open_recording' },
      },
    ])
  await userEvent.keyboard('{Escape}')
  await expect
    .element(page.getByRole('dialog', { name: PREMIUM_RECORDINGS_TITLE }))
    .not.toBeInTheDocument()

  await section.getByRole('row', { name: new RegExp(`^${PLAY} Henry Reed`) }).click()
  await expect.poll(() => vi.mocked(player.play).mock.calls.length).toBe(1)
  expect(vi.mocked(player.play).mock.calls[0]![0]).toEqual({ kind: 'link', id: 'l1' })
})

it('keeps a locked recording locked, and its swipe still offers Remove', async () => {
  const db = openTestDb()
  await db.entitlements.put(entitlementRow())
  await db.recordings.bulkPut(oldestRecordings())
  await seedTune(db, 't1', 'Old Joe Clark')
  await db.recordings.put(recordingRow('r1', { tune_id: 't1', label: 'Recording 1' }))
  await db.recording_files.put(
    recordingFile('r1', { blob: new Blob(['x'], { type: 'audio/mp4' }) }),
  )
  await renderApp({ path: '/catalog/t1', db, frame: PHONE, density: 'touch' })
  const section = tunePage().getByRole('region', { name: RECORDINGS_SECTION })
  await section.getByRole('button', { name: countRecordings(1), exact: true }).click()
  const row = section.getByRole('row', { name: /^Recording 1/ })
  await expect.element(row).toHaveAccessibleDescription(LOCKED)
  await swipeLeft(row, 200)
  await expect.element(row.getByRole('button', { name: REMOVE, exact: true })).toBeVisible()
})

it('reports retry_recording when a refused retry opens the Plan sheet', async () => {
  const db = openTestDb()
  await db.entitlements.put(entitlementRow())
  await db.recordings.bulkPut(oldestRecordings())
  await seedTune(db, 't1', 'Old Joe Clark')
  await db.recordings.put(
    recordingRow('r1', {
      tune_id: 't1',
      label: 'Second part',
      state: 'failed',
      split_from_id: 'oldest-1',
    }),
  )
  const analytics = recordingAnalytics()
  await renderApp({
    path: '/catalog/t1',
    db,
    frame: PHONE,
    wrap: (app) => <AnalyticsProvider client={analytics}>{app}</AnalyticsProvider>,
  })
  const section = tunePage().getByRole('region', { name: RECORDINGS_SECTION })
  await section.getByRole('button', { name: countRecordings(1), exact: true }).click()
  await section.getByRole('button', { name: retryName('transcode', 'Second part') }).click()
  await expect
    .poll(() => analytics.sends().filter((send) => send.name === 'premium_offer_shown'))
    .toMatchObject([{ props: { action: 'retry_recording' } }])
})

it('keeps a tune on screen on wide until the next one has read', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Arkansas Traveler')
  await seedTune(db, 't2', 'Bonaparte’s Retreat')
  const { router } = await renderApp({ path: '/catalog/t1', db, frame: WIDE })
  await expect.element(pageTitle()).toHaveTextContent('Arkansas Traveler')

  const main = tunePage().element()
  // A page that has read shows its sections, not its title alone.
  const titled = () =>
    [...main.querySelectorAll('h1')].some(
      (h1) =>
        h1.checkVisibility() &&
        ['Arkansas Traveler', 'Bonaparte’s Retreat'].includes(h1.textContent ?? ''),
    ) &&
    [...main.querySelectorAll('h2')].some(
      (h2) => h2.checkVisibility() && h2.textContent === NOTES_SECTION,
    )
  let blank = false
  const observer = new MutationObserver(() => {
    if (!titled()) blank = true
  })
  observer.observe(main, { subtree: true, childList: true, attributes: true, characterData: true })
  onTestFinished(() => observer.disconnect())

  const types: string[][] = []
  const original = document.startViewTransition.bind(document)
  document.startViewTransition = ((arg: StartViewTransitionOptions) => {
    types.push([...(arg.types ?? [])])
    return original(arg)
  }) as typeof document.startViewTransition
  onTestFinished(() => {
    document.startViewTransition = original
  })

  await router.navigate('/catalog/t2', { replace: true })
  await expect.element(pageTitle()).toHaveTextContent('Bonaparte’s Retreat')
  expect(blank).toBe(false)
  // One transition, the swap's cross-fade; the next page mounting hidden starts none.
  await expect.poll(() => types).toEqual([['tune-swap']])
})

it('leaves for the parent without a view transition', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Sally Goodin')
  await renderApp({ path: '/catalog/t1', db, frame: PHONE })
  await expect.element(pageTitle()).toHaveTextContent('Sally Goodin')
  let started = 0
  const original = document.startViewTransition.bind(document)
  document.startViewTransition = ((arg: StartViewTransitionOptions) => {
    started++
    return original(arg)
  }) as typeof document.startViewTransition
  onTestFinished(() => {
    document.startViewTransition = original
  })
  await tunePage().getByRole('link', { name: CATALOG.label, exact: true }).click()
  await expect.element(page.getByRole('main', { name: CATALOG.label })).toBeVisible()
  expect(started).toBe(0)
})

it('saves an attribute typed in an open editor when browser Back leaves the page', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Forked Deer', { alternate_titles: ['Earl'] })
  const { router } = await renderApp({ path: '/catalog', db, frame: WIDE })
  await page.getByRole('row', { name: /Forked Deer/ }).click()
  await expect.element(pageTitle()).toHaveTextContent('Forked Deer')
  await tunePage()
    .getByRole('button', { name: attributeRowName(DETAIL_LABELS.alternate_titles, 'Earl') })
    .click()
  await page.getByRole('textbox', { name: DETAIL_LABELS.alternate_titles }).fill('Kenny Baker')
  await router.navigate(-1)
  await expect.poll(path(router)).toBe(CATALOG.root)
  await expect
    .poll(async () => (await db.tunes.get('t1'))?.alternate_titles)
    .toEqual(['Kenny Baker'])
})

it.each([
  ['tune', (db: CrosstuneDb) => db.tunes.update('t1', { deleted_at: '2026-02-01T00:00:00.000Z' })],
  [
    "tune's user row",
    (db: CrosstuneDb) => db.user_tunes.update('u-t1', { deleted_at: '2026-02-01T00:00:00.000Z' }),
  ],
] as const)(
  'closes an open attribute editor with nothing written when the %s is deleted elsewhere',
  async (_, remove) => {
    const db = openTestDb()
    await seedTune(db, 't1', 'Forked Deer', { alternate_titles: ['Earl'] })
    const { router } = await renderApp({ path: '/catalog/t1', db, frame: WIDE })
    await tunePage()
      .getByRole('button', { name: attributeRowName(DETAIL_LABELS.alternate_titles, 'Earl') })
      .click()
    const dialog = page.getByRole('dialog', { name: DETAIL_LABELS.alternate_titles })
    await page.getByRole('textbox', { name: DETAIL_LABELS.alternate_titles }).fill('Someone')
    await remove(db)
    await expect.element(dialog).not.toBeInTheDocument()
    await expect.poll(path(router)).toBe(CATALOG.root)
    expect((await db.tunes.get('t1'))?.alternate_titles).toEqual(['Earl'])
    expect(page.getByRole('alert').elements()).toHaveLength(0)
  },
)
