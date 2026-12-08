import { beforeEach, expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { deleteRecording } from '../../commands/recordings'
import { META_RECORDINGS_ORIGIN, setStorage } from '../../db/meta'
import type { CrosstuneDb } from '../../db/schema'
import { providerLabel } from '../links/display'
import { NOT_AUDIO_ERROR } from './addAudioFiles'
import { recordingCountLabel } from './arrangeRecordings'
import { downloadName, openTuneName, playName } from './recordingNames'
import {
  FILED_HEADER,
  MY_RECORDINGS,
  NO_RECORDINGS_HINT,
  NO_RECORDINGS_TITLE,
  SEARCH_RECORDINGS,
  SOURCE_SECTION,
  STORAGE_USED,
  UNFILED_HEADER,
  IMPORT_AUDIO,
} from './recordingsCopy'
import { SORT_LABELS } from './sortCopy'

import { openTestDb } from '../../test/db'
import {
  entitlementRow,
  oldestRecordings,
  recordingFile,
  recordingRow,
  tuneRow,
  userTuneRow,
} from '../../test/rows'
import { MUST_SPLIT } from '../../text/format'
import { PREMIUM_RECORDINGS_TITLE } from '../plan/planCopy'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { DONE } from '../../ui/confirmCopy'
import { FILTERS, filtersLabel, removeFilterLabel, RESET } from '../../ui/filterCopy'
import { SORT_CONTROL_LEAD } from '../../ui/sortCopy'
import { destination } from '../../layout/destinations'
import { CHOOSE_FROM_RECORDING, NO_TUNE_SELECTED } from '../../layout/DetailEmpty'
import { renderApp } from '../../test/renderApp'
import { TUNE } from '../tune/tunePageCopy'
import { NOTHING_MATCHES } from '../catalog/catalogCopy'
import { DROP_TO_IMPORT } from './DropOverlay'
import { RECORDINGS_FILTER_ROW } from './RecordingsScreen'

const PHONE = { width: 390, height: 844 }
const WIDE = { width: 1280, height: 800 }
const RECORDINGS = destination('recordings')
const SLIPPERY = providerLabel({ provider: 'slippery_hill' })

let db: CrosstuneDb
// The list is the page's main while it is the only pane, and a region beside a page.
let listRole: 'main' | 'region' = 'region'

beforeEach(() => {
  db = openTestDb()
  listRole = 'region'
  // The sort choice is held in memory once read; a cleared-storage event resets it.
  window.dispatchEvent(new StorageEvent('storage', { key: null }))
})

function show(frame = WIDE) {
  listRole = frame === WIDE ? 'region' : 'main'
  return renderApp({ path: RECORDINGS.root, db, frame })
}

// A tune page's own Recordings section keeps the same name, so the column is the one that
// holds the recordings search.
const column = () =>
  page
    .getByRole(listRole, { name: RECORDINGS.label, exact: true })
    .filter({ has: page.getByRole('searchbox', { name: SEARCH_RECORDINGS }) })
const filters = (name = FILTERS) => column().getByRole('button', { name, exact: true })
const token = (value: string) =>
  column().getByRole('button', { name: removeFilterLabel(value), exact: true })
const row = (name: string) => column().getByRole('row', { name: new RegExp(name) })
const sheet = () => page.getByRole('dialog', { name: FILTERS })

/** The column's group headings, in order. */
const groupHeadings = () =>
  [...column().element().querySelectorAll('section[aria-labelledby] > div > h2')].map(
    (heading) => heading.textContent,
  )

async function chooseSource(label: string) {
  await filters().click()
  await sheet()
    .getByRole('button', { name: new RegExp(SOURCE_SECTION) })
    .click()
  await page.getByRole('option', { name: label, exact: true }).click()
  await sheet().getByRole('button', { name: DONE, exact: true }).click()
  await expect.element(sheet()).not.toBeInTheDocument()
}

async function seedTunes() {
  await db.tunes.bulkPut([tuneRow('joy', "Soldier's Joy"), tuneRow('hen', 'Cluck Old Hen')])
  await db.user_tunes.bulkPut([userTuneRow('u-joy', 'joy'), userTuneRow('u-hen', 'hen')])
}

it('shows no Filters while loading, nor with only own recordings', async () => {
  let release = () => {}
  const gate = new Promise<void>((resolve) => (release = resolve))
  const get = db.meta.get.bind(db.meta) as (key: string) => Promise<unknown>
  vi.spyOn(db.meta, 'get').mockImplementation(((key: string) =>
    key === META_RECORDINGS_ORIGIN ? gate.then(() => get(key)) : get(key)) as never)
  await db.recordings.put(recordingRow('r1', { label: 'Jam recording', origin: 'slippery_hill' }))
  await show()
  await expect.element(column().getByRole('searchbox', { name: SEARCH_RECORDINGS })).toBeVisible()
  await expect.element(filters()).not.toBeInTheDocument()
  release()
  await expect.element(filters()).toBeEnabled()
  await db.recordings.put(recordingRow('r1', { label: 'Jam recording' }))
  await expect.element(column().getByText(recordingCountLabel(1, 1), { exact: true })).toBeVisible()
  await expect.element(filters()).not.toBeInTheDocument()
})

it('shows Filters once an import arrives, and a source narrows the list behind a token', async () => {
  await db.recordings.put(recordingRow('r1', { label: 'Jam recording' }))
  await show()
  await expect.element(row('Jam recording')).toBeVisible()
  await expect.element(filters()).not.toBeInTheDocument()
  await db.recordings.put(
    recordingRow('r2', { label: 'Imported recording', origin: 'slippery_hill' }),
  )
  await expect.element(filters()).toBeEnabled()
  await chooseSource(SLIPPERY)
  await expect.element(token(SLIPPERY)).toBeVisible()
  await expect.element(filters(filtersLabel(1))).toBeVisible()
  await expect.element(row('Imported recording')).toBeVisible()
  await expect.element(row('Jam recording')).not.toBeInTheDocument()
  await token(SLIPPERY).click()
  await expect.element(row('Jam recording')).toBeVisible()
  await chooseSource(MY_RECORDINGS)
  await expect.element(token(MY_RECORDINGS)).toBeVisible()
  await expect.element(row('Imported recording')).not.toBeInTheDocument()
})

it("keeps Filters and its token once a set source's import is deleted, so Reset returns to All", async () => {
  // Set by an earlier session.
  await db.meta.put({ key: META_RECORDINGS_ORIGIN, value: 'slippery_hill' })
  await db.recordings.bulkPut([
    recordingRow('r1', { label: 'Jam recording' }),
    recordingRow('r2', { label: 'Imported recording', origin: 'slippery_hill' }),
  ])
  await show()
  await expect.element(row('Imported recording')).toBeVisible()
  await deleteRecording(db, 'r2')
  await expect.element(row('Imported recording')).not.toBeInTheDocument()
  await expect.element(token(SLIPPERY)).toBeVisible()
  await expect.element(filters(filtersLabel(1))).toBeEnabled()
  await filters(filtersLabel(1)).click()
  await expect
    .element(sheet().getByRole('button', { name: new RegExp(SOURCE_SECTION) }))
    .toHaveTextContent(SLIPPERY)
  await sheet().getByRole('button', { name: RESET, exact: true }).click()
  await sheet().getByRole('button', { name: DONE, exact: true }).click()
  await expect.element(sheet()).not.toBeInTheDocument()
  await expect.element(row('Jam recording')).toBeVisible()
  await expect.element(token(SLIPPERY)).not.toBeInTheDocument()
  await expect.element(filters()).not.toBeInTheDocument()
  // The control that opened the sheet is gone, so focus lands on the column's title.
  await expect
    .element(column().getByRole('heading', { level: 1, name: RECORDINGS.label }))
    .toHaveFocus()
  await expect.poll(async () => (await db.meta.get(META_RECORDINGS_ORIGIN))?.value).toBe('all')
})

it("the bar's Filters button opens the recordings filters on the phone", async () => {
  await db.meta.put({ key: META_RECORDINGS_ORIGIN, value: 'slippery_hill' })
  await db.recordings.bulkPut([recordingRow('r1', { label: 'Jam recording' })])
  await show(PHONE)
  const bar = column().element().querySelector('[data-root-bar]') as HTMLElement
  const barFilters = column()
    .getByCss('[data-root-bar]')
    .getByRole('button', { name: filtersLabel(1) })
  await expect.element(barFilters).toBeVisible()
  expect(bar.querySelector('[data-set]')).not.toBeNull()
  await barFilters.click()
  await expect.element(sheet()).toBeVisible()
  await sheet().getByRole('button', { name: DONE, exact: true }).click()
  await expect.element(sheet()).not.toBeInTheDocument()
  await expect.element(barFilters).toHaveFocus()
})

const filterRow = () => column().getByRole('group', { name: RECORDINGS_FILTER_ROW })

it("the phone's filter row holds only the set source, never a Filters capsule", async () => {
  await db.recordings.bulkPut([
    recordingRow('r1', { label: 'Jam recording' }),
    recordingRow('r2', { label: 'Imported recording', origin: 'slippery_hill' }),
  ])
  await show(PHONE)
  await expect.element(row('Jam recording')).toBeVisible()
  // Something to filter but nothing set: the bar's button is there and the row is not.
  await expect.element(filters()).toBeEnabled()
  await expect.element(filterRow()).not.toBeInTheDocument()
  await db.meta.put({ key: META_RECORDINGS_ORIGIN, value: 'slippery_hill' })
  await expect.element(filterRow()).toBeVisible()
  await expect.poll(() => filterRow().getByRole('button').elements()).toHaveLength(1)
  await expect
    .element(filterRow().getByRole('button', { name: removeFilterLabel(SLIPPERY) }))
    .toBeVisible()
  await expect.element(filterRow().getByRole('button', { name: FILTERS })).not.toBeInTheDocument()
  await expect
    .element(filterRow().getByRole('button', { name: filtersLabel(1) }))
    .not.toBeInTheDocument()
})

it('keeps the Filters capsule in the row off the phone', async () => {
  await db.recordings.bulkPut([
    recordingRow('r1', { label: 'Jam recording' }),
    recordingRow('r2', { label: 'Imported recording', origin: 'slippery_hill' }),
  ])
  await show()
  await expect.element(filterRow().getByRole('button', { name: FILTERS })).toBeVisible()
})

it('moves focus to the title when Filters goes after its sheet has closed', async () => {
  await db.meta.put({ key: META_RECORDINGS_ORIGIN, value: 'slippery_hill' })
  await db.recordings.bulkPut([recordingRow('r1', { label: 'Jam recording' })])
  await show()
  await filters(filtersLabel(1)).click()
  await sheet().getByRole('button', { name: DONE, exact: true }).click()
  await expect.element(sheet()).not.toBeInTheDocument()
  await expect.element(filters(filtersLabel(1))).toHaveFocus()
  // The source write lands only after the sheet is gone, as a slow device's would.
  await db.meta.put({ key: META_RECORDINGS_ORIGIN, value: 'all' })
  await expect.element(filters()).not.toBeInTheDocument()
  await expect
    .element(column().getByRole('heading', { level: 1, name: RECORDINGS.label }))
    .toHaveFocus()
})

it('moves focus to the title when a frame passes before the closed sheet leaves the page', async () => {
  await db.meta.put({ key: META_RECORDINGS_ORIGIN, value: 'slippery_hill' })
  await db.recordings.bulkPut([recordingRow('r1', { label: 'Jam recording' })])
  await show()
  await filters(filtersLabel(1)).click()
  await sheet().getByRole('button', { name: RESET, exact: true }).click()
  await expect.element(filters()).not.toBeInTheDocument()
  // A frame that runs before React commits the sheet's removal, as on a loaded device.
  vi.spyOn(window, 'requestAnimationFrame').mockImplementation((callback) => {
    queueMicrotask(() => callback(performance.now()))
    return 0
  })
  await sheet().getByRole('button', { name: DONE, exact: true }).click()
  await expect.element(sheet()).not.toBeInTheDocument()
  await expect
    .element(column().getByRole('heading', { level: 1, name: RECORDINGS.label }))
    .toHaveFocus()
})

it('moves focus to the title when removing the token leaves nothing to filter', async () => {
  await db.meta.put({ key: META_RECORDINGS_ORIGIN, value: 'slippery_hill' })
  await db.recordings.bulkPut([recordingRow('r1', { label: 'Jam recording' })])
  await show()
  await expect.element(token(SLIPPERY)).toBeVisible()
  ;(token(SLIPPERY).element() as HTMLElement).focus()
  await userEvent.keyboard('{Enter}')
  await expect.element(filters()).not.toBeInTheDocument()
  await expect
    .element(column().getByRole('heading', { level: 1, name: RECORDINGS.label }))
    .toHaveFocus()
})

it("the phone's token removal leaves focus on the title as the row goes", async () => {
  await db.meta.put({ key: META_RECORDINGS_ORIGIN, value: 'slippery_hill' })
  await db.recordings.bulkPut([recordingRow('r1', { label: 'Jam recording' })])
  await show(PHONE)
  await expect.element(token(SLIPPERY)).toBeVisible()
  ;(token(SLIPPERY).element() as HTMLElement).focus()
  await userEvent.keyboard('{Enter}')
  await expect.element(filterRow()).not.toBeInTheDocument()
  await expect
    .element(column().getByRole('heading', { level: 1, name: RECORDINGS.label }))
    .toHaveFocus()
})

it('heads Unfiled, then each tune under the Tune sort, as plain section headings', async () => {
  await seedTunes()
  await db.recordings.bulkPut([
    recordingRow('r1', { label: 'Jam recording' }),
    recordingRow('r2', { label: 'Joy recording', tune_id: 'joy' }),
    recordingRow('r3', { label: 'Hen recording', tune_id: 'hen' }),
  ])
  const { router } = await show()
  await expect.poll(groupHeadings).toEqual([UNFILED_HEADER, FILED_HEADER])
  await column()
    .getByRole('button', { name: new RegExp(`^${SORT_CONTROL_LEAD} `) })
    .click()
  await page.getByRole('menuitemradio', { name: new RegExp(SORT_LABELS.tune) }).click()
  await expect.poll(groupHeadings).toEqual([UNFILED_HEADER, 'Cluck Old Hen', "Soldier's Joy"])
  const group = column().getByRole('heading', { name: 'Cluck Old Hen', level: 2 })
  await group.getByRole('link', { name: 'Cluck Old Hen' }).click()
  await expect.poll(() => router.state.location.pathname).toBe(`${RECORDINGS.root}/hen`)
  await expect
    .element(page.getByRole('main', { name: TUNE }).getByRole('heading', { level: 1 }))
    .toHaveTextContent('Cluck Old Hen')
  await expect.element(row('Hen recording')).toBeVisible()
})

it('names the way to a tune in the empty detail column on wide', async () => {
  await show()
  const detail = page.getByRole('main', { name: TUNE })
  await expect.element(detail.getByRole('heading', { name: NO_TUNE_SELECTED })).toBeVisible()
  await expect.element(detail.getByText(CHOOSE_FROM_RECORDING)).toBeVisible()
})

it('shows the list and the tune side by side on a wide deep link', async () => {
  await seedTunes()
  await db.recordings.put(recordingRow('r2', { label: 'Joy recording', tune_id: 'joy' }))
  await renderApp({ path: `${RECORDINGS.root}/joy`, db, frame: WIDE })
  await expect.element(row('Joy recording')).toBeVisible()
  await expect
    .element(page.getByRole('main', { name: TUNE }).getByRole('heading', { level: 1 }))
    .toHaveTextContent("Soldier's Joy")
})

it('moves between rows with the arrows and leaves the open tune alone on wide', async () => {
  await seedTunes()
  await db.recordings.bulkPut([
    recordingRow('r1', { label: 'Joy recording', tune_id: 'joy' }),
    recordingRow('r2', { label: 'Hen recording', tune_id: 'hen' }),
  ])
  const { router } = await renderApp({ path: `${RECORDINGS.root}/joy`, db, frame: WIDE })
  const detailTitle = page.getByRole('main', { name: TUNE }).getByRole('heading', { level: 1 })
  await expect.element(detailTitle).toHaveTextContent("Soldier's Joy")
  await expect.element(row('Joy recording')).toBeVisible()
  await expect.element(row('Hen recording')).toBeVisible()
  const rows = column().getByRole('row').elements() as HTMLElement[]
  const [first, second] = rows
  first!.focus()
  await userEvent.keyboard('{ArrowDown}')
  await expect.poll(() => document.activeElement).toBe(second)
  await userEvent.keyboard('{ArrowUp}')
  await expect.poll(() => document.activeElement).toBe(first)
  await expect.poll(() => router.state.location.pathname).toBe(`${RECORDINGS.root}/joy`)
  await expect.element(detailTitle).toHaveTextContent("Soldier's Joy")
})

it("pushes a filed recording's tune from its tune line on the phone", async () => {
  await seedTunes()
  await db.recordings.put(recordingRow('r2', { label: 'Joy recording', tune_id: 'joy' }))
  const { router } = await show(PHONE)
  await expect.element(row('Joy recording')).toBeVisible()
  const list = column().element()
  await row('Joy recording')
    .getByRole('button', { name: openTuneName("Soldier's Joy") })
    .click()
  await expect.poll(() => router.state.location.pathname).toBe(`${RECORDINGS.root}/joy`)
  await expect.poll(() => list.checkVisibility()).toBe(false)
  await expect
    .element(page.getByRole('main', { name: TUNE }).getByRole('heading', { level: 1 }))
    .toHaveTextContent("Soldier's Joy")
})

it('sits the storage summary after the last group', async () => {
  await setStorage(db, { used_bytes: 1_000_000, quota_bytes: 2_000_000, max_file_bytes: 500_000 })
  await seedTunes()
  await db.recordings.bulkPut([
    recordingRow('r1', { label: 'Jam recording' }),
    recordingRow('r2', { label: 'Joy recording', tune_id: 'joy' }),
  ])
  await show()
  const storage = column().getByRole('progressbar', { name: STORAGE_USED })
  await expect.element(storage).toBeVisible()
  await expect.element(row('Joy recording')).toBeVisible()
  const sections = column().element().querySelectorAll('section[aria-labelledby]')
  const last = sections[sections.length - 1]!
  expect(
    last.compareDocumentPosition(storage.element()) & Node.DOCUMENT_POSITION_FOLLOWING,
  ).toBeTruthy()
})

it('says a captured recording over the per-file limit must be split to upload', async () => {
  await setStorage(db, { used_bytes: 0, quota_bytes: 2_000_000, max_file_bytes: 500 })
  await db.recordings.put(recordingRow('r1', { label: 'Long session' }))
  await db.recording_files.put(
    recordingFile('r1', {
      blob: new Blob(['x'], { type: 'audio/mp4' }),
      local_state: 'captured',
      local_duration_ms: 60_000,
      bytes: 501,
    }),
  )
  await show()
  await expect.element(row('Long session')).toHaveTextContent(MUST_SPLIT)
})

it('hides the storage summary while there are no recordings', async () => {
  await setStorage(db, { used_bytes: 0, quota_bytes: 2_000_000, max_file_bytes: 500_000 })
  await show()
  await expect.element(column().getByText(NO_RECORDINGS_TITLE)).toBeVisible()
  await expect.element(column().getByRole('progressbar')).not.toBeInTheDocument()
})

const placeholderRows = () => column().element().querySelectorAll('[data-placeholder-row]').length

it('draws no placeholder rows when a search matches no recording', async () => {
  await db.recordings.put(recordingRow('r1', { label: 'Jam recording' }))
  await show()
  await expect.element(row('Jam recording')).toBeVisible()
  await column().getByRole('searchbox', { name: SEARCH_RECORDINGS }).fill('zzz')
  await expect.element(column().getByRole('heading', { name: NOTHING_MATCHES })).toBeVisible()
  expect(placeholderRows()).toBe(0)
})

it('draws recording rows on an empty screen, with an import that opens the audio picker', async () => {
  await show()
  await expect.element(column().getByText(NO_RECORDINGS_HINT)).toBeVisible()
  await expect.poll(placeholderRows).toBeGreaterThan(0)
  const input = column().element().querySelector<HTMLInputElement>('input[type="file"]')!
  const picked = vi.spyOn(input, 'click').mockImplementation(() => {})
  const imports = column().getByRole('button', { name: IMPORT_AUDIO })
  await expect.poll(() => imports.elements().length).toBe(2)
  await imports.last().click()
  await expect.poll(() => picked).toHaveBeenCalledOnce()
})

it('pulses the record button on the first visit to empty Recordings only', async () => {
  const ring = () => page.getByTestId('record-control').getByTestId('attention-ring')
  const first = await show()
  await expect.element(ring()).toBeInTheDocument()
  first.unmount()
  await show()
  await expect
    .element(column().getByRole('heading', { name: NO_RECORDINGS_TITLE }))
    .toHaveStyle({ opacity: '1' })
  // The pulse would start with the entrance and outlast it, so it shows by now if it plays.
  // A retrying assertion would wait out a pulse that did play.
  expect(ring().elements()).toEqual([])
})

it.each([
  ['wide', WIDE],
  ['phone', PHONE],
])('shows the record pulse on the %s frame', async (_, frame) => {
  const ring = () => page.getByTestId('record-control').getByTestId('attention-ring')
  await show(frame)
  await expect.element(ring()).toBeInTheDocument()
  // A ring that skipped its animation sits at its last keyframe, fully faded.
  await expect.poll(() => Number(getComputedStyle(ring().element()).opacity)).toBeGreaterThan(0)
})

/** Fires a file drag event on the column, as a drag from the desktop would. */
function drag(type: 'dragenter' | 'dragleave' | 'drop', files: File[], relatedTarget?: Element) {
  const dataTransfer = new DataTransfer()
  for (const file of files) dataTransfer.items.add(file)
  column()
    .getByRole('searchbox', { name: SEARCH_RECORDINGS })
    .element()
    .dispatchEvent(
      new DragEvent(type, { bubbles: true, cancelable: true, dataTransfer, relatedTarget }),
    )
}

it('imports a dropped audio file, and refuses a dropped text file', async () => {
  await show()
  await expect.element(column().getByText(NO_RECORDINGS_TITLE)).toBeVisible()
  drag('drop', [new File(['abc'], 'jam.m4a', { type: 'audio/mp4' })])
  await expect.element(row('jam')).toBeVisible()
  drag('drop', [new File(['x'], 'notes.txt', { type: 'text/plain' })])
  await expect.element(column().getByRole('alert')).toHaveTextContent(NOT_AUDIO_ERROR)
})

it('imports the audio files picked from Import', async () => {
  await show()
  await expect.element(column().getByRole('button', { name: IMPORT_AUDIO })).toBeVisible()
  const input = column().element().querySelector<HTMLInputElement>('input[type="file"]')!
  expect(input.multiple).toBe(true)
  expect(input.accept).toBe('audio/*')
  await userEvent.upload(input, [
    new File(['abc'], 'jam.m4a', { type: 'audio/mp4' }),
    new File(['abc'], 'reel.wav', { type: 'audio/wav' }),
  ])
  await expect.element(row('jam')).toBeVisible()
  await expect.element(row('reel')).toBeVisible()
})

it('outlines the column under the pane bar while files are dragged over it', async () => {
  await db.recordings.put(recordingRow('r1', { label: 'Jam recording' }))
  await show()
  await expect.element(row('Jam recording')).toBeVisible()
  drag('dragenter', [new File(['abc'], 'jam.m4a', { type: 'audio/mp4' })])
  const overlay = column().getByText(DROP_TO_IMPORT)
  await expect.element(overlay).toBeVisible()
  const bar = column().element().querySelector('[data-pane-bar]')!
  const box = () => overlay.element().closest('[data-drop-overlay]')!.firstElementChild!
  await expect
    .poll(() => box().getBoundingClientRect().top >= bar.getBoundingClientRect().bottom)
    .toBe(true)
  drag('dragleave', [], document.body)
  await expect.element(overlay).not.toBeInTheDocument()
})

it('outlines the column right under the pinned phone bar once the list has scrolled', async () => {
  await db.recordings.bulkPut(
    Array.from({ length: 30 }, (_, i) => recordingRow(`r${i}`, { label: `Recording ${i}` })),
  )
  await show(PHONE)
  await expect.element(row('Recording 29')).toBeInTheDocument()
  const scroller = document.querySelector<HTMLElement>('[data-column="list"]')!
  const bar = document.querySelector<HTMLElement>('[data-root-search]')!
  const scrolled = new Promise((resolve) =>
    scroller.addEventListener('scroll', resolve, { once: true }),
  )
  scroller.scrollTop = 600
  await scrolled
  await expect
    .element(column().getByCss('[data-root-bar]'))
    .toHaveAttribute('data-collapsed', 'true')
  drag('dragenter', [new File(['abc'], 'jam.m4a', { type: 'audio/mp4' })])
  const overlay = column().getByText(DROP_TO_IMPORT)
  await expect.element(overlay).toBeVisible()
  const anchor = () => overlay.element().closest('[data-drop-overlay]')!
  // The outline hangs from an anchor that sits at the bar's visible bottom.
  await expect
    .poll(() =>
      Math.round(anchor().getBoundingClientRect().top - bar.getBoundingClientRect().bottom),
    )
    .toBe(0)
  drag('dragleave', [], document.body)
  await expect.element(overlay).not.toBeInTheDocument()
})

it('dims the recordings past the fifth on a free plan and answers their play with Premium', async () => {
  await db.entitlements.put(entitlementRow())
  await db.recordings.bulkPut(oldestRecordings())
  await db.tunes.put(tuneRow('hen', 'Cluck Old Hen'))
  await db.user_tunes.put(userTuneRow('u-hen', 'hen'))
  await db.recordings.put(recordingRow('r1', { label: 'Jam recording', state: 'ready' }))
  await db.recordings.put(
    recordingRow('r2', { label: 'Hen recording', tune_id: 'hen', state: 'ready' }),
  )
  for (const id of ['oldest-5', 'r1', 'r2']) {
    await db.recording_files.put(
      recordingFile(id, { local_state: 'uploaded', blob: new Blob(['audio']) }),
    )
  }
  const analytics = recordingAnalytics()
  listRole = 'region'
  await renderApp({
    path: RECORDINGS.root,
    db,
    frame: WIDE,
    wrap: (app) => <AnalyticsProvider client={analytics}>{app}</AnalyticsProvider>,
  })
  for (const name of ['Jam recording', 'Hen recording']) {
    await expect.element(column().getByRole('row', { name: new RegExp(`^${name}`) })).toBeVisible()
    await expect.element(row(name)).toHaveAttribute('data-dimmed')
  }
  await expect.element(row('Oldest 5')).not.toHaveAttribute('data-dimmed')
  await row('Hen recording')
    .getByRole('button', { name: playName('Hen recording'), exact: true })
    .click()
  await expect
    .element(
      page
        .getByRole('dialog', { name: PREMIUM_RECORDINGS_TITLE })
        .getByRole('heading', { name: PREMIUM_RECORDINGS_TITLE }),
    )
    .toBeVisible()
  await expect
    .poll(() => analytics.sends().filter((send) => send.name === 'premium_offer_shown'))
    .toEqual([
      {
        name: 'premium_offer_shown',
        props: { reason: 'recordings', action: 'open_recording' },
      },
    ])
})

it('offers a download for a recording the server holds on a free plan, and a tap fetches it', async () => {
  await db.entitlements.put(entitlementRow())
  await db.recordings.bulkPut(oldestRecordings())
  await db.recordings.put(recordingRow('r1', { label: 'Jam recording', state: 'ready' }))
  const download = vi.fn(async () => null)
  listRole = 'region'
  await renderApp({ path: RECORDINGS.root, db, frame: WIDE, sync: { download } })
  await expect.element(row('Jam recording')).not.toHaveAttribute('data-dimmed')
  await row('Jam recording')
    .getByRole('button', { name: downloadName('Jam recording'), exact: true })
    .click()
  await expect.poll(() => download.mock.calls).toEqual([['r1']])
})
