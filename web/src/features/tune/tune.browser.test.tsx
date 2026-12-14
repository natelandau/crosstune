import { page, userEvent } from 'vitest/browser'
import { expect, it, onTestFinished, vi } from 'vitest'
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
import { ADD_SCANS, CHOOSE_SCAN_FILES, unreadableFilesMessage } from '../scans/scanCopy'
import { addToList, createList } from '../../commands/lists'
import { deleteTunesCopy, deleteTuneTitle } from './deleteTuneMessage'
import {
  ADD_LYRICS,
  ADD_SCAN,
  ADDING_SCAN,
  EDIT_ALL_DETAILS,
  EDIT_TITLE,
  EDIT_TUNE,
  LYRICS_SECTION,
  NOTES_SAVE_HINT,
  NOTES_SECTION,
  OPEN_LYRICS,
  RECORDINGS_SECTION,
  WRITE_A_NOTE,
} from './tuneScreenCopy'
import { ADD_DETAIL, attributeRowName, DETAILS_SECTION, LISTS_GROUP } from './attributeCopy'
import { DETAIL_LABELS } from './detailFields'
import { addedDay } from '../../text/format'
import { DATE_ADDED } from '../../ui/attributes/attributesCopy'
import { DONE } from '../../ui/confirmCopy'
import { lyricsTitle } from '../lyrics/lyricsCopy'
import { openTestDb } from '../../test/db'
import {
  entitlementRow,
  oldestRecordings,
  linkRow,
  recordingFile,
  recordingRow,
  tuneRow,
  userTuneRow,
} from '../../test/rows'
import { fakePlaybackEngine, fakePlayer } from '../../test/providers'
import { PREMIUM_RECORDINGS_TITLE } from '../plan/planCopy'
import { countRecordings } from '../recordings/recordingsCopy'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { TUNE } from './tunePageCopy'
import { TUNE_TITLE_LABEL } from './tuneFormCopy'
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
import { SEARCH_NEEDS_CONNECTION } from '../links/findRecordingsCopy'
import { destination } from '../../layout/destinations'
import { renderApp } from '../../test/renderApp'
import { DELETE } from '../../ui/Confirm'
import { swipeLeft } from '../../test/gestures'
import type { TuneFormLauncher } from './formLauncher'
import { tuneTitleTransition } from './TuneHeader'

// A passthrough a test can hold once; every other test reads its files for real.
vi.mock('../scans/prepareImage', async (original) => {
  const actual = await original<typeof images>()
  return { ...actual, prepareImage: vi.fn(actual.prepareImage) }
})

const PHONE = { width: 390, height: 844 }
const WIDE = { width: 1280, height: 800 }
/** Split, where the detail column is too narrow for the attributes column. */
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
/** A length custom property on the root, in px; a rem value counts the root's font size. */
const rootPx = (name: string) => {
  const root = getComputedStyle(document.documentElement)
  const value = root.getPropertyValue(name).trim()
  return value.endsWith('rem') ? parseFloat(value) * parseFloat(root.fontSize) : parseFloat(value)
}
const middle = (element: Element | Range) => {
  const box = element.getBoundingClientRect()
  return box.top + box.height / 2
}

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
] as const)("%s puts More on the title's row, centered on its first line", async (_, frame) => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Cluck Old Hen')
  await renderApp({ path: '/catalog/t1', db, frame })
  const more = tunePage().getByRole('button', { name: MORE_ACTIONS })
  await expect.element(more).toBeVisible()
  await expect.poll(barButtons).toEqual([])
  await expect.element(pageTitle()).toHaveTextContent('Cluck Old Hen')
  await expect
    .poll(() => Math.abs(middle(more.element()) - middle(pageTitle().element())))
    .toBeLessThanOrEqual(1)
  await expect
    .poll(() => more.element().getBoundingClientRect().left)
    .toBeGreaterThan(pageTitle().element().getBoundingClientRect().right)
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
  for (const name of [RECORD, PASTE_LINK, SEARCH_ONLINE]) {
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
    await seedWithLyrics(db, { composer: 'Kenny Baker' })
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

it.each([
  ['phone', PHONE],
  ['a wide window', { width: 1920, height: 900 }],
] as const)(
  'draws the page in one column no wider than the readable width on %s',
  async (_, frame) => {
    const db = openTestDb()
    await seedTune(db, 't1', 'Cluck Old Hen', { composer: 'Kenny Baker' })
    await db.recording_links.put(linkRow('l1', 't1', { title: 'Henry Reed' }))
    await renderApp({ path: '/catalog/t1', db, frame })
    const recordings = tunePage().getByRole('region', { name: RECORDINGS_SECTION })
    const details = tunePage().getByRole('region', { name: DETAILS_SECTION })
    await expect.element(details).toBeVisible()
    const box = (element: Element) => element.getBoundingClientRect()
    await expect
      .poll(() => Math.abs(box(details.element()).left - box(recordings.element()).left))
      .toBeLessThan(1)
    await expect
      .poll(() => box(details.element()).top)
      .toBeGreaterThan(box(recordings.element()).bottom)
    await expect
      .poll(() => box(recordings.element()).width)
      .toBeLessThanOrEqual(rootPx('--container-page'))
  },
)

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
    await expect.poll(() => row.element().querySelector('[data-media-glyph]')).toBeNull()
    await expect.poll(() => row.element().querySelector('[data-row-ring]')).toBeNull()
    await row.getByText('Fast recording', { exact: true }).click()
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
  await expect.poll(() => recordingRows.elements().length).toBe(0)

  await line.click()
  await expect.element(line).toHaveAttribute('aria-expanded', 'true')
  await expect.poll(() => recordingRows.elements().length).toBe(3)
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

it('gives the row title and the page title one transition name while a tune opens', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Sally Goodin')
  await seedTune(db, 't2', 'Soldier’s Joy')
  await seedTune(db, 't3', 'Sugar Hill')
  await renderApp({ path: '/catalog', db, frame: PHONE })
  // Every element that carries any tune title name, so a second named row would show.
  const named = () =>
    [...document.querySelectorAll<HTMLElement>('*')]
      .filter(
        (el) =>
          el.checkVisibility() &&
          getComputedStyle(el).viewTransitionName.startsWith(tuneTitleTransition('')),
      )
      .map((el) => `${el.tagName} ${getComputedStyle(el).viewTransitionName}`)
  const seen: { before: string[]; after: string[] }[] = []
  const original = document.startViewTransition.bind(document)
  document.startViewTransition = ((arg: StartViewTransitionOptions) => {
    const before = named()
    const update = arg.update
    return original({
      ...arg,
      update: async () => {
        await update?.()
        seen.push({ before, after: named() })
      },
    })
  }) as typeof document.startViewTransition
  onTestFinished(() => {
    document.startViewTransition = original
  })

  await page.getByRole('row', { name: /Sally Goodin/ }).click()
  await expect.element(pageTitle()).toHaveTextContent('Sally Goodin')
  await expect.poll(() => seen.length).toBeGreaterThan(0)
  expect(seen[0]!.before).toEqual([`SPAN ${tuneTitleTransition('t1')}`])
  expect(seen[0]!.after).toEqual([`H1 ${tuneTitleTransition('t1')}`])
})

it('names neither title for a transition on wide, where the list stays', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Sally Goodin')
  await renderApp({ path: '/catalog', db, frame: WIDE })
  const row = page.getByRole('row', { name: /Sally Goodin/ })
  await row.click()
  await expect.element(pageTitle()).toHaveTextContent('Sally Goodin')
  const title = row.element().querySelector('[data-row-title]')!
  expect(getComputedStyle(title).viewTransitionName).toBe('none')
  // The page title lifts with the page instead.
  expect(getComputedStyle(pageTitle().element()).viewTransitionName).toBe('none')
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

it.each([
  ['phone', PHONE, 'touch'],
  ['wide', WIDE, 'pointer'],
] as const)(
  'lines the Recordings box and the lyrics tile up with the section headings on %s',
  async (_, frame, density) => {
    const db = openTestDb()
    await seedTune(db, 't1', "Soldier's Joy", {
      lyrics: 'Grasshopper sitting on a sweet potato vine',
    })
    await db.recordings.put(
      recordingRow('r1', { tune_id: 't1', label: 'Fast recording', duration_ms: 90_000 }),
    )
    await db.recording_links.put(
      linkRow('l1', 't1', { title: 'Henry Reed', url: 'https://example.com/joy' }),
    )
    await renderApp({ path: '/catalog/t1', db, frame, density })
    const recordings = tunePage().getByRole('region', { name: RECORDINGS_SECTION })
    await expect.element(recordings.getByText('Henry Reed')).toBeVisible()
    const lyrics = tunePage()
      .getByRole('region', { name: LYRICS_SECTION })
      .getByRole('button', { name: OPEN_LYRICS, exact: true })
    await expect.element(lyrics).toBeVisible()
    const left = (element: Element) => element.getBoundingClientRect().left
    const edge = () => left(recordings.getByRole('heading', { name: RECORDINGS_SECTION }).element())
    const titles = () => [...recordings.element().querySelectorAll('[data-row-title]')]
    await expect.poll(() => titles().length).toBe(2)
    await expect.poll(() => Math.abs(left(titles()[0]!) - left(titles()[1]!))).toBeLessThan(1)
    const box = recordings.getByRole('grid', { name: RECORDINGS_SECTION })
    await expect.poll(() => Math.abs(left(box.element()) - edge())).toBeLessThan(1)
    await expect.poll(() => Math.abs(left(lyrics.element()) - edge())).toBeLessThan(1)
  },
)

it('saves an attribute typed in an open editor when browser Back leaves the page', async () => {
  const db = openTestDb()
  await seedTune(db, 't1', 'Forked Deer', { composer: 'Earl' })
  const { router } = await renderApp({ path: '/catalog', db, frame: WIDE })
  await page.getByRole('row', { name: /Forked Deer/ }).click()
  await expect.element(pageTitle()).toHaveTextContent('Forked Deer')
  await tunePage()
    .getByRole('button', { name: attributeRowName(DETAIL_LABELS.composer, 'Earl') })
    .click()
  await page.getByRole('combobox', { name: DETAIL_LABELS.composer }).fill('Kenny Baker')
  await router.navigate(-1)
  await expect.poll(path(router)).toBe(CATALOG.root)
  await expect.poll(async () => (await db.tunes.get('t1'))?.composer).toBe('Kenny Baker')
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
    await seedTune(db, 't1', 'Forked Deer', { composer: 'Earl' })
    const { router } = await renderApp({ path: '/catalog/t1', db, frame: WIDE })
    await tunePage()
      .getByRole('button', { name: attributeRowName(DETAIL_LABELS.composer, 'Earl') })
      .click()
    const dialog = page.getByRole('dialog', { name: DETAIL_LABELS.composer })
    await page.getByRole('combobox', { name: DETAIL_LABELS.composer }).fill('Someone')
    await remove(db)
    await expect.element(dialog).not.toBeInTheDocument()
    await expect.poll(path(router)).toBe(CATALOG.root)
    expect((await db.tunes.get('t1'))?.composer).toBe('Earl')
    expect(page.getByRole('alert').elements()).toHaveLength(0)
  },
)
