import { act } from '@testing-library/react'
import { beforeEach, expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { NO_INSTRUMENTS } from '../settings/useInstruments'
import { deleteRecording } from '../../commands/recordings'
import { setInstruments } from '../../commands/settings'
import { META_RECORDINGS_FILTERS, setStorage } from '../../db/meta'
import type { CrosstuneDb } from '../../db/schema'
import { NOT_AUDIO_ERROR } from './addAudioFiles'
import { downloadName, openTuneName, playName } from './recordingNames'
import {
  FILED_HEADER,
  NO_RECORDINGS_HINT,
  NO_RECORDINGS_TITLE,
  SEARCH_RECORDINGS,
  STORAGE_USED,
  UNFILED_HEADER,
  IMPORT_AUDIO,
} from './recordingsCopy'
import { SORT_LABELS } from './sortCopy'

import { openTestDb } from '../../test/db'
import { holdSettingsRead } from '../../test/holdSettingsRead'
import {
  entitlementRow,
  oldestRecordings,
  recordingFile,
  recordingRow,
  tuneRow,
  userTuneRow,
} from '../../test/rows'
import { MUST_SPLIT, RECORDING } from '../../text/format'
import { PREMIUM_RECORDINGS_TITLE } from '../plan/planCopy'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { DONE } from '../../ui/confirmCopy'
import { FILTERS, filtersLabel, removeFilterLabel, RESET } from '../../ui/filterCopy'
import { SORT_CONTROL_LEAD } from '../../ui/sortCopy'
import { destination } from '../../layout/destinations'
import { CHOOSE_FROM_RECORDING, NO_TUNE_SELECTED } from '../../layout/DetailEmpty'
import type { Density } from '../../platform/density'
import { renderApp } from '../../test/renderApp'
import { tapAt } from '../../test/tap'
import { TUNE } from '../tune/tunePageCopy'
import { NOTHING_MATCHES } from '../catalog/catalogCopy'
import { DROP_TO_IMPORT } from './DropOverlay'
import { RECORDINGS_FILTER_ROW } from './RecordingsScreen'

import {
  DEFAULT_RECORDINGS_FILTERS,
  RECORDINGS_FILTER_LABELS,
  recordingsFilterLabel,
  recordingsFilterTokenLabel,
  type RecordingsFilterField,
  type RecordingsFilters,
} from './recordingsFilters'
import { NOT_SET } from '../../ui/fieldCopy'
import { KEY, spokenKey } from '../../ui/keyName'

const PHONE = { width: 390, height: 844 }
const WIDE = { width: 1280, height: 800 }
const RECORDINGS = destination('recordings')
const SOURCE = 'Slippery-Hill'
const SOURCE_TOKEN = recordingsFilterTokenLabel(
  'source',
  { kind: 'is', value: SOURCE },
  NO_INSTRUMENTS,
)
const SOURCE_SET: RecordingsFilters = {
  ...DEFAULT_RECORDINGS_FILTERS,
  source: { kind: 'is', value: SOURCE },
}

let db: CrosstuneDb
// The list is the page's main while it is the only pane, and a region beside a page.
let listRole: 'main' | 'region' = 'region'

beforeEach(() => {
  db = openTestDb()
  listRole = 'region'
  // The sort choice is held in memory once read; a cleared-storage event resets it.
  window.dispatchEvent(new StorageEvent('storage', { key: null }))
})

function show(frame = WIDE, density?: Density) {
  listRole = frame === WIDE ? 'region' : 'main'
  return renderApp({ path: RECORDINGS.root, db, frame, density })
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

async function choose(field: RecordingsFilterField, option: string) {
  await sheet()
    .getByRole('button', { name: new RegExp(recordingsFilterLabel(field, NO_INSTRUMENTS)) })
    .click()
  await page.getByRole('option', { name: option, exact: true }).click()
}

async function chooseFilter(field: RecordingsFilterField, option: string, count = 1) {
  await filters(count > 1 ? filtersLabel(count - 1) : FILTERS).click()
  await choose(field, option)
  await sheet().getByRole('button', { name: DONE, exact: true }).click()
  await expect.element(sheet()).not.toBeInTheDocument()
}

/** Stores the filters as an earlier session left them. */
const storeFilters = (filters: RecordingsFilters) =>
  db.meta.put({ key: META_RECORDINGS_FILTERS, value: filters })

const title = () => column().getByRole('heading', { level: 1, name: RECORDINGS.label })

async function seedTunes() {
  await db.tunes.bulkPut([tuneRow('joy', "Soldier's Joy"), tuneRow('hen', 'Cluck Old Hen')])
  await db.user_tunes.bulkPut([userTuneRow('u-joy', 'joy'), userTuneRow('u-hen', 'hen')])
}

it('shows no Filters while loading, nor with no recordings', async () => {
  let release = () => {}
  const gate = new Promise<void>((resolve) => (release = resolve))
  const get = db.meta.get.bind(db.meta) as (key: string) => Promise<unknown>
  vi.spyOn(db.meta, 'get').mockImplementation(((key: string) =>
    key === META_RECORDINGS_FILTERS ? gate.then(() => get(key)) : get(key)) as never)
  await show()
  await expect.element(column().getByRole('searchbox', { name: SEARCH_RECORDINGS })).toBeVisible()
  release()
  await expect.element(column().getByText(NO_RECORDINGS_TITLE, { exact: true })).toBeVisible()
  await expect.element(filters()).not.toBeInTheDocument()
  await db.recordings.put(recordingRow('r1', { label: 'Jam recording' }))
  await expect.element(filters()).toBeEnabled()
})

it('narrows by a source, then by recordings with no source, behind a token', async () => {
  await db.recordings.bulkPut([
    recordingRow('r1', { label: 'Jam recording' }),
    recordingRow('r2', { label: 'Imported recording', source_name: SOURCE }),
  ])
  await show()
  await chooseFilter('source', SOURCE)
  await expect.element(token(SOURCE_TOKEN)).toBeVisible()
  await expect.element(filters(filtersLabel(1))).toBeVisible()
  await expect.element(row('Imported recording')).toBeVisible()
  await expect.element(row('Jam recording')).not.toBeInTheDocument()
  await filters(filtersLabel(1)).click()
  await choose('source', NOT_SET)
  await sheet().getByRole('button', { name: DONE, exact: true }).click()
  const notSet = recordingsFilterTokenLabel('source', { kind: 'not_set' }, NO_INSTRUMENTS)
  await expect.element(token(notSet)).toBeVisible()
  await expect.element(row('Jam recording')).toBeVisible()
  await expect.element(row('Imported recording')).not.toBeInTheDocument()
  await token(notSet).click()
  await expect.element(row('Imported recording')).toBeVisible()
  await expect.element(filters()).toBeVisible()
})

it('narrows by a player any recording lists and by a key, one token each', async () => {
  await db.recordings.bulkPut([
    recordingRow('r1', { label: 'Duet', player_names: ['Ben', 'Ruth'], key: 'D' }),
    recordingRow('r2', { label: 'Trio', player_names: ['ruth', 'Ada'], key: 'Bb' }),
    recordingRow('r3', { label: 'Solo', player_names: ['Ada'] }),
  ])
  await show()
  await chooseFilter('players', 'Ruth')
  await expect.element(row('Duet')).toBeVisible()
  await expect.element(row('Trio')).toBeVisible()
  await expect.element(row('Solo')).not.toBeInTheDocument()
  // A key option reads in words, as every key control does.
  await chooseFilter('key', 'B flat', 2)
  await expect.element(filters(filtersLabel(2))).toBeVisible()
  await expect.element(row('Duet')).not.toBeInTheDocument()
  await expect.element(row('Trio')).toBeVisible()
  // The capsule shows the key as written and is named with it in words.
  const keyToken = token(`${KEY}: ${spokenKey('Bb')}`)
  await expect
    .element(keyToken)
    .toHaveTextContent(
      recordingsFilterTokenLabel('key', { kind: 'is', value: 'Bb' }, NO_INSTRUMENTS),
    )
  await keyToken.click()
  await expect.element(row('Duet')).toBeVisible()
  await expect
    .element(
      token(recordingsFilterTokenLabel('players', { kind: 'is', value: 'Ruth' }, NO_INSTRUMENTS)),
    )
    .toBeVisible()
})

it('narrows by the tuning of an instrument the musician plays', async () => {
  await setInstruments(db, 'user_1', ['violin'])
  await db.recordings.bulkPut([
    recordingRow('r1', { label: 'Cross tuned', tunings: { violin: { tuning: 'AEAE' } } }),
    recordingRow('r2', { label: 'Standard tuned', tunings: { violin: { tuning: 'GDAE' } } }),
  ])
  await show()
  await chooseFilter('tuning:violin', 'AEAE')
  await expect.element(row('Cross tuned')).toBeVisible()
  await expect.element(row('Standard tuned')).not.toBeInTheDocument()
  await expect
    .element(
      token(
        recordingsFilterTokenLabel('tuning:violin', { kind: 'is', value: 'AEAE' }, NO_INSTRUMENTS),
      ),
    )
    .toBeVisible()
})

it("keeps a set source's choice once its last recording is deleted, so Reset returns to Any", async () => {
  await storeFilters(SOURCE_SET)
  await db.recordings.bulkPut([
    recordingRow('r1', { label: 'Jam recording' }),
    recordingRow('r2', { label: 'Imported recording', source_name: SOURCE }),
  ])
  await show()
  await expect.element(row('Imported recording')).toBeVisible()
  await deleteRecording(db, 'r2')
  await expect.element(row('Imported recording')).not.toBeInTheDocument()
  await expect.element(token(SOURCE_TOKEN)).toBeVisible()
  await filters(filtersLabel(1)).click()
  await expect
    .element(sheet().getByRole('button', { name: new RegExp(RECORDINGS_FILTER_LABELS.source) }))
    .toHaveTextContent(SOURCE)
  await sheet().getByRole('button', { name: RESET, exact: true }).click()
  await sheet().getByRole('button', { name: DONE, exact: true }).click()
  await expect.element(sheet()).not.toBeInTheDocument()
  await expect.element(row('Jam recording')).toBeVisible()
  await expect.element(token(SOURCE_TOKEN)).not.toBeInTheDocument()
  await expect
    .poll(async () => (await db.meta.get(META_RECORDINGS_FILTERS))?.value)
    .toEqual(DEFAULT_RECORDINGS_FILTERS)
})

it("the bar's Filters button opens the recordings filters on the phone", async () => {
  await storeFilters(SOURCE_SET)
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

it("the phone's filter row holds only the set filters, never a Filters capsule", async () => {
  await db.recordings.bulkPut([recordingRow('r1', { label: 'Jam recording' })])
  await show(PHONE)
  await expect.element(row('Jam recording')).toBeVisible()
  // Something to filter but nothing set: the bar's button is there and the row is not.
  await expect.element(filters()).toBeEnabled()
  await expect.element(filterRow()).not.toBeInTheDocument()
  await storeFilters(SOURCE_SET)
  await expect.element(filterRow()).toBeVisible()
  await expect.element(filterRow().getByRole('button')).toHaveLength(1)
  await expect
    .element(filterRow().getByRole('button', { name: removeFilterLabel(SOURCE_TOKEN) }))
    .toBeVisible()
  await expect.element(filterRow().getByRole('button', { name: FILTERS })).not.toBeInTheDocument()
})

it('names no saved tuning filter on the phone until the instruments are read', async () => {
  const pick = { kind: 'is', value: 'Sawmill (gDGCD)' } as const
  const played = new Set(['violin', 'five_string_banjo'] as const)
  await setInstruments(db, 'user_1', [...played])
  await storeFilters({ ...DEFAULT_RECORDINGS_FILTERS, 'tuning:five_string_banjo': pick })
  const releaseSettings = holdSettingsRead(db)
  const readMeta = vi.spyOn(db.meta, 'get')
  await show(PHONE)
  const filterRead = () =>
    readMeta.mock.calls.findIndex(([key]) => (key as unknown) === META_RECORDINGS_FILTERS)
  await expect.poll(() => readMeta.mock.settledResults[filterRead()]?.type).toBe('fulfilled')
  await new Promise(requestAnimationFrame)
  await new Promise(requestAnimationFrame)
  await expect.element(filterRow()).not.toBeInTheDocument()
  releaseSettings()
  await expect
    .element(token(recordingsFilterTokenLabel('tuning:five_string_banjo', pick, played)))
    .toBeVisible()
})

it('keeps the Filters capsule in the row off the phone', async () => {
  await db.recordings.bulkPut([recordingRow('r1', { label: 'Jam recording' })])
  await show()
  await expect.element(filterRow().getByRole('button', { name: FILTERS })).toBeVisible()
})

// With no recordings, Filters shows only while a filter is set, so clearing it takes Filters away.
it('moves focus to the title when Filters goes after its sheet has closed', async () => {
  await storeFilters(SOURCE_SET)
  await show()
  await filters(filtersLabel(1)).click()
  await sheet().getByRole('button', { name: DONE, exact: true }).click()
  await expect.element(sheet()).not.toBeInTheDocument()
  await expect.element(filters(filtersLabel(1))).toHaveFocus()
  // The filter write lands only after the sheet is gone, as a slow device's would.
  await storeFilters(DEFAULT_RECORDINGS_FILTERS)
  await expect.element(filters()).not.toBeInTheDocument()
  await expect.element(title()).toHaveFocus()
})

it('moves focus to the title when a frame passes before the closed sheet leaves the page', async () => {
  await storeFilters(SOURCE_SET)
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
  await expect.element(title()).toHaveFocus()
})

it('moves focus to the title when removing the token leaves nothing to filter', async () => {
  await storeFilters(SOURCE_SET)
  await show()
  await expect.element(token(SOURCE_TOKEN)).toBeVisible()
  ;(token(SOURCE_TOKEN).element() as HTMLElement).focus()
  await userEvent.keyboard('{Enter}')
  await expect.element(filters()).not.toBeInTheDocument()
  await expect.element(title()).toHaveFocus()
})

it("the phone's token removal leaves focus on the title as the row goes", async () => {
  await storeFilters(SOURCE_SET)
  await db.recordings.bulkPut([recordingRow('r1', { label: 'Jam recording' })])
  await show(PHONE)
  await expect.element(token(SOURCE_TOKEN)).toBeVisible()
  ;(token(SOURCE_TOKEN).element() as HTMLElement).focus()
  await userEvent.keyboard('{Enter}')
  await expect.element(filterRow()).not.toBeInTheDocument()
  await expect.element(title()).toHaveFocus()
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
  await expect.element(second!).toHaveFocus()
  await userEvent.keyboard('{ArrowUp}')
  await expect.element(first!).toHaveFocus()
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

it.each(['Q', "Soldier's Joy"])('gives the tune line of %s a full touch target', async (title) => {
  await db.tunes.put(tuneRow('line', title))
  await db.recordings.put(recordingRow('r2', { label: 'Joy recording', tune_id: 'line' }))
  await show(PHONE, 'touch')
  const line = row('Joy recording').getByRole('button', { name: openTuneName(title) })
  await expect.element(line).toBeVisible()
  const { width, height } = line.element().getBoundingClientRect()
  expect(width).toBeGreaterThanOrEqual(44)
  expect(height).toBeGreaterThanOrEqual(44)
})

it.each<[string, string, (line: DOMRect) => { x: number; y: number }]>([
  ['the tune', 'on the tune line', (line) => ({ x: line.left + 20, y: line.top + 2 })],
  ['the recording', 'just above it', (line) => ({ x: line.left + 20, y: line.top - 4 })],
  ['the recording', 'just below it', (line) => ({ x: line.left + 20, y: line.bottom + 4 })],
  ['the recording', 'just past its end', (line) => ({ x: line.right + 6, y: line.top + 22 })],
  ['the recording', 'far past its end', (line) => ({ x: line.right + 60, y: line.top + 22 })],
])('opens %s from a tap %s', async (opened, _, at) => {
  await db.tunes.put(tuneRow('line', "Soldier's Joy"))
  await db.recordings.put(recordingRow('r2', { label: 'Joy recording', tune_id: 'line' }))
  const { router } = await show(PHONE, 'touch')
  const line = row('Joy recording').getByRole('button', { name: openTuneName("Soldier's Joy") })
  await expect.element(line).toBeVisible()
  await tapAt(at(line.element().getBoundingClientRect()))
  await expect
    .element(page.getByRole('main', { name: opened === 'the tune' ? TUNE : RECORDING }))
    .toBeVisible()
  await expect
    .poll(() => router.state.location.pathname)
    .toBe(opened === 'the tune' ? `${RECORDINGS.root}/line` : `${RECORDINGS.root}/recording/r2`)
})

it.each(['heading', 'tune line'])(
  'keeps the map view in the address of a tune opened from its %s',
  async (from) => {
    await seedTunes()
    await db.recordings.put(recordingRow('r2', { label: 'Joy recording', tune_id: 'joy' }))
    const { router } = await show(WIDE)
    await act(() => router.navigate(`${RECORDINGS.root}?view=map`))
    await expect.element(row('Joy recording')).toBeVisible()
    if (from === 'heading') {
      await column()
        .getByRole('button', { name: new RegExp(`^${SORT_CONTROL_LEAD} `) })
        .click()
      await page.getByRole('menuitemradio', { name: new RegExp(SORT_LABELS.tune) }).click()
      // A heading is drawn only under the Tune sort.
      await column().getByRole('link', { name: "Soldier's Joy" }).click()
    } else
      await row('Joy recording')
        .getByRole('button', { name: openTuneName("Soldier's Joy") })
        .click()
    await expect.poll(() => router.state.location.pathname).toBe(`${RECORDINGS.root}/joy`)
    expect(router.state.location.search).toBe('?view=map')
  },
)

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
  await expect.element(imports).toHaveLength(2)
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

it('shows the drop message while files are dragged over the column', async () => {
  await db.recordings.put(recordingRow('r1', { label: 'Jam recording' }))
  await show()
  await expect.element(row('Jam recording')).toBeVisible()
  drag('dragenter', [new File(['abc'], 'jam.m4a', { type: 'audio/mp4' })])
  const overlay = column().getByText(DROP_TO_IMPORT)
  await expect.element(overlay).toBeVisible()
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
