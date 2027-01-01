import type { CalendarDay } from '../../ui/form/calendarDay'
import { expect, it, vi } from 'vitest'
import { page, userEvent, type Locator } from 'vitest/browser'
import { updateRecording } from '../../commands/recordings'
import { createTune } from '../../commands/tunes'
import type { CrosstuneDb } from '../../db/schema'
import { recordingPath } from '../../layout/tuneHome'
import { MapKitContext } from '../../platform/useMapKit'
import { openTestDb } from '../../test/db'
import { fakeMapKit, type FakeMapKitOptions } from '../../test/fakeMapKit'
import { PHONE, WIDE } from '../../test/practice'
import { typeDate } from '../../test/dateField'
import { pressPage } from '../../test/pressPage'
import { fakePlaybackEngine } from '../../test/providers'
import { renderApp } from '../../test/renderApp'
import { placeRow, recordingFile, recordingRow, tuneRow, userTuneRow } from '../../test/rows'
import { DONE } from '../../ui/confirmCopy'
import { NOT_SET } from '../../ui/fieldCopy'
import { CLEAR_DATE, DAY_LABEL, MONTH_LABEL, YEAR_LABEL } from '../../ui/partialDate'
import { recordedTime } from '../../text/format'
import { recordedAtNote } from '../recordings/recordingCopy'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { DATE_ADDED } from '../../ui/attributes/attributesCopy'
import { addedDay } from '../../text/format'
import { recordingAnalytics } from '../../usage/testing'
import { addTypedTitleLabel, SEARCH_TUNES } from '../catalog/catalogCopy'
import {
  linkToTuneName,
  CLEAR_LOCATION,
  LOCATION_LABEL,
  LOCATION_NAME_LABEL,
  NOTES_LABEL,
  PLAYERS_LABEL,
  pickLocationName,
  RENAME_THIS_LOCATION,
} from '../recordings/recordingsCopy'
import { RECORDED_HEADER } from '../stats/copy'
import { ADD_PART_MODE, DETAIL_LABELS, PART_MODE_LABELS } from '../tune/detailFields'
import { FIND_A_PLACE } from './location/locationEditorCopy'
import {
  ADD_LOCATION,
  DETAILS,
  LINK_TO_TUNE,
  LINK_LABEL,
  LINKED_TUNE_LABEL,
  openSourceLabel,
  REMOVE_FROM_TUNE,
  SOURCE_LABEL,
} from './recordingPageCopy'
import { ADD_DETAIL } from '../tune/attributeCopy'
import { RECORDING_NOT_LINKED } from '../tune/linkRecordingCopy'
import { tuneNotAddedMessage } from '../tune/tuneScreenCopy'
import { KEY, spokenKey } from '../../ui/keyName'
import { NAME_LABEL, renameTitle } from '../names/namesCopy'

vi.mock('../../commands/recordings', { spy: true })
vi.mock('../../commands/tunes', { spy: true })

const TUNE_PATH = '/catalog/t1'
const FAST = 'Fast version'

async function seed(db: CrosstuneDb) {
  await db.tunes.put(tuneRow('t1', 'Old Joe Clark'))
  await db.user_tunes.put(userTuneRow('u-t1', 't1'))
  await db.recordings.put(
    recordingRow('rA', {
      tune_id: 't1',
      label: FAST,
      duration_ms: 60_000,
      source_duration_ms: 60_000,
    }),
  )
  await db.recording_files.put(
    recordingFile('rA', {
      blob: new Blob(['x'], { type: 'audio/mp4' }),
      local_duration_ms: 60_000,
    }),
  )
}

const title = () => page.getByRole('heading', { level: 1, name: FAST, exact: true })

async function mount(
  frame = WIDE,
  {
    before,
    mapkit,
  }: {
    before?: (db: CrosstuneDb) => Promise<unknown>
    /** MapKit's fake; left out, MapKit never loads. */
    mapkit?: FakeMapKitOptions
  } = {},
) {
  const db = openTestDb()
  await seed(db)
  await before?.(db)
  const analytics = recordingAnalytics()
  await renderApp({
    path: recordingPath(TUNE_PATH, 'rA'),
    db,
    frame,
    playbackEngine: fakePlaybackEngine(),
    wrap: (app) => (
      <AnalyticsProvider client={analytics}>
        <MapKitContext.Provider value={async () => (mapkit ? fakeMapKit(mapkit).mapkit : null)}>
          {app}
        </MapKitContext.Provider>
      </AnalyticsProvider>
    ),
  })
  await expect.element(title()).toBeVisible()
  return { db, analytics }
}

/** Details under practice on a wide page. */
const attributes = () => page.getByRole('region', { name: DETAILS, exact: true })
/** A row of the wide page's Details, by its label and the value it shows, or any value. */
const row = (label: string, value?: string) =>
  attributes().getByRole('button', {
    name: value === undefined ? new RegExp(`^${label}, `) : `${label}, ${value}`,
    exact: true,
  })
const editor = (label: string) => page.getByRole('dialog', { name: label })
// Held as long as a person holds a click, so the page draws frames between press and release.
const pressOutside = () => pressPage({ position: { x: 400, y: 600 }, delay: 100 })
const sent = (analytics: ReturnType<typeof recordingAnalytics>, name: string) =>
  analytics.sends().filter((send) => send.name === name)

it('files under a tune from the Linked Tune row', async () => {
  const { db, analytics } = await mount()
  const { tuneId } = await createTune(
    db,
    { composer_names: [], title: 'Cluck Old Hen' },
    { learned_from_names: [], status: 'known' },
  )
  await row(LINKED_TUNE_LABEL, 'Old Joe Clark').click()
  const picker = editor(LINKED_TUNE_LABEL)
  await expect
    .element(picker.getByRole('row', { name: linkToTuneName('Old Joe Clark'), exact: true }))
    .toHaveAttribute('aria-selected', 'true')
  await expect
    .element(picker.getByRole('row', { name: linkToTuneName('Cluck Old Hen'), exact: true }))
    .not.toHaveAttribute('aria-selected')
  await picker.getByRole('searchbox', { name: SEARCH_TUNES }).fill('cluck')
  await picker.getByRole('row', { name: linkToTuneName('Cluck Old Hen'), exact: true }).click()
  await expect.element(picker).not.toBeInTheDocument()
  await expect.poll(async () => (await db.recordings.get('rA'))?.tune_id).toBe(tuneId)
  await expect.element(row(LINKED_TUNE_LABEL, 'Cluck Old Hen')).toBeVisible()
  await expect
    .poll(() => sent(analytics, 'recording_filed'))
    .toEqual([
      {
        name: 'recording_filed',
        props: { from: 'other_tune', origin: 'recorded', recording_id: 'rA', tune_id: tuneId },
      },
    ])
})

it('files under the match Enter picks in the tune search', async () => {
  const { db } = await mount()
  const { tuneId } = await createTune(
    db,
    { composer_names: [], title: 'Cluck Old Hen' },
    { learned_from_names: [], status: 'known' },
  )
  await row(LINKED_TUNE_LABEL, 'Old Joe Clark').click()
  await editor(LINKED_TUNE_LABEL)
    .getByRole('searchbox', { name: SEARCH_TUNES })
    .fill('Cluck Old Hen')
  await userEvent.keyboard('{Enter}')
  await expect.poll(async () => (await db.recordings.get('rA'))?.tune_id).toBe(tuneId)
  await expect.element(editor(LINKED_TUNE_LABEL)).not.toBeInTheDocument()
})

it('files under a tune made from the typed title, staying on the page', async () => {
  const { db, analytics } = await mount()
  await row(LINKED_TUNE_LABEL, 'Old Joe Clark').click()
  const picker = editor(LINKED_TUNE_LABEL)
  await picker.getByRole('searchbox', { name: SEARCH_TUNES }).fill('Sally Goodin')
  await picker
    .getByRole('button', {
      name: addTypedTitleLabel({ kind: 'create', title: 'Sally Goodin', another: false }),
    })
    .click()
  await expect.element(picker).not.toBeInTheDocument()
  await expect.element(row(LINKED_TUNE_LABEL, 'Sally Goodin')).toBeVisible()
  const created = async () => (await db.tunes.where('title').equals('Sally Goodin').first())?.id
  await expect.poll(created).toBeDefined()
  const tuneId = await created()
  await expect.poll(async () => (await db.recordings.get('rA'))?.tune_id).toBe(tuneId)
  await expect
    .poll(() => sent(analytics, 'tune_created')[0]?.props)
    .toMatchObject({ source: 'recording' })
  await expect.poll(() => sent(analytics, 'recording_filed')).toHaveLength(1)
  await expect.element(title()).toBeVisible()
})

it.each([
  {
    refused: 'the tune is',
    refuse: () => vi.mocked(createTune).mockRejectedValueOnce(new Error('Disk full')),
    message: tuneNotAddedMessage('Sally Goodin'),
  },
  {
    refused: 'only its link is',
    refuse: () => vi.mocked(updateRecording).mockRejectedValueOnce(new Error('Disk full')),
    message: RECORDING_NOT_LINKED,
  },
])('says in Details when a tune made there cannot be used: $refused refused', async (refusal) => {
  await mount()
  refusal.refuse()
  await row(LINKED_TUNE_LABEL, 'Old Joe Clark').click()
  const picker = editor(LINKED_TUNE_LABEL)
  await picker.getByRole('searchbox', { name: SEARCH_TUNES }).fill('Sally Goodin')
  await picker
    .getByRole('button', {
      name: addTypedTitleLabel({ kind: 'create', title: 'Sally Goodin', another: false }),
    })
    .click()
  await expect.element(attributes().getByRole('alert')).toHaveTextContent(refusal.message)
})

it('unfiles from the Linked Tune row', async () => {
  const { db, analytics } = await mount()
  await row(LINKED_TUNE_LABEL, 'Old Joe Clark').click()
  await editor(LINKED_TUNE_LABEL).getByRole('button', { name: REMOVE_FROM_TUNE }).click()
  await expect.element(editor(LINKED_TUNE_LABEL)).not.toBeInTheDocument()
  await expect.poll(async () => (await db.recordings.get('rA'))?.tune_id).toBeNull()
  await expect.element(attributes().getByRole('button', { name: LINK_TO_TUNE })).toBeVisible()
  expect(row(LINKED_TUNE_LABEL).query()).toBeNull()
  await expect
    .poll(() => sent(analytics, 'recording_unfiled'))
    .toEqual([{ name: 'recording_unfiled', props: { origin: 'recorded', recording_id: 'rA' } }])
})

const LONG_DATE = new Intl.DateTimeFormat(undefined, { dateStyle: 'long', timeZone: 'UTC' })
/** A day's cell in the Recorded calendar, found by the full date it is named by. */
const dayCell = (date: CalendarDay) =>
  editor(RECORDED_HEADER)
    .getByRole('grid')
    .getByRole('button', {
      name: new RegExp(LONG_DATE.format(Date.UTC(date.year, date.month - 1, date.day))),
    })
const MONTH_NAME = new Intl.DateTimeFormat(undefined, {
  month: 'long',
  year: 'numeric',
  timeZone: 'UTC',
})
const monthCell = (year: number, month: number) =>
  editor(RECORDED_HEADER).getByRole('option', {
    name: MONTH_NAME.format(Date.UTC(year, month - 1)),
    exact: true,
  })
const recordedRow = () =>
  attributes().getByRole('button', { name: new RegExp(`^${RECORDED_HEADER}, `) })
const stored = async (db: CrosstuneDb) => {
  const recording = await db.recordings.get('rA')
  return { at: recording?.recorded_at, precision: recording?.recorded_precision }
}
const ELEVEN_ON_SEP_24 = new Date(2026, 8, 24, 11, 0).toISOString()
const atElevenOnSep24 = (db: CrosstuneDb) =>
  db.recordings.update('rA', { recorded_at: ELEVEN_ON_SEP_24, recorded_precision: 'time' })

it('opens a year-only recorded date on Year, and saves it back as a year', async () => {
  const { db } = await mount(WIDE, {
    before: (db) =>
      db.recordings.update('rA', {
        recorded_at: '1998-01-01T00:00:00.000Z',
        recorded_precision: 'year',
      }),
  })
  await recordedRow().click()
  const date = editor(RECORDED_HEADER)
  await expect.element(date.getByRole('radio', { name: YEAR_LABEL })).toBeChecked()
  await expect
    .element(date.getByRole('option', { name: '1998', exact: true }))
    .toHaveAttribute('aria-selected', 'true')
  await date.getByRole('option', { name: '2001', exact: true }).click()
  await pressOutside()
  await expect.element(date).not.toBeInTheDocument()
  await expect.poll(() => stored(db)).toEqual({ at: '2001-01-01T00:00:00.000Z', precision: 'year' })
})

it('hides the time of day until a day is picked, and keeps it on the new day', async () => {
  const { db } = await mount(WIDE, { before: atElevenOnSep24 })
  await recordedRow().click()
  const date = editor(RECORDED_HEADER)
  const time = date.getByText(recordedAtNote(recordedTime(ELEVEN_ON_SEP_24)))
  // Back from Month the day is gone, and the time waits for one.
  await date.getByRole('radio', { name: MONTH_LABEL }).click()
  await date.getByRole('radio', { name: DAY_LABEL }).click()
  await expect.element(time).not.toBeInTheDocument()
  await dayCell({ year: 2026, month: 9, day: 20 }).click()
  await expect.element(date).toBeVisible()
  await expect.element(time).toBeVisible()
  await pressOutside()
  await expect
    .poll(() => stored(db))
    .toEqual({ at: new Date(2026, 8, 20, 11, 0).toISOString(), precision: 'time' })
})

it('saves nothing when a typed day turns into one it cannot take before a press outside', async () => {
  const { db } = await mount(WIDE, { before: atElevenOnSep24 })
  await recordedRow().click()
  const date = editor(RECORDED_HEADER)
  await typeDate(date, { year: 2026, month: 9, day: 20 })
  // A day after today cannot be picked, so the field holds no day.
  await typeDate(date, { year: 2099, month: 9, day: 20 })
  await pressOutside()
  await expect.element(date).not.toBeInTheDocument()
  expect(await stored(db)).toEqual({ at: ELEVEN_ON_SEP_24, precision: 'time' })
})

it('picking the stored date and closing writes nothing', async () => {
  const { db } = await mount(WIDE, { before: atElevenOnSep24 })
  const before = await db.recordings.get('rA')
  await recordedRow().click()
  const date = editor(RECORDED_HEADER)
  await dayCell({ year: 2026, month: 9, day: 24 }).click()
  await pressOutside()
  await expect.element(date).not.toBeInTheDocument()
  expect((await db.recordings.get('rA'))?.updated_at).toBe(before?.updated_at)
})

it('saves nothing when Escape closes the recorded date with a changed day', async () => {
  const { db } = await mount(WIDE, { before: atElevenOnSep24 })
  await recordedRow().click()
  const date = editor(RECORDED_HEADER)
  await dayCell({ year: 2026, month: 9, day: 20 }).click()
  await userEvent.keyboard('{Escape}')
  await expect.element(date).not.toBeInTheDocument()
  expect(await stored(db)).toEqual({ at: ELEVEN_ON_SEP_24, precision: 'time' })
})

it.each([DAY_LABEL, MONTH_LABEL, YEAR_LABEL])(
  'clears the recorded date with Clear Date on %s',
  async (view) => {
    const { db } = await mount(WIDE, { before: atElevenOnSep24 })
    await recordedRow().click()
    const date = editor(RECORDED_HEADER)
    await date.getByRole('radio', { name: view }).click()
    await date.getByRole('button', { name: CLEAR_DATE, exact: true }).click()
    await expect.element(date).not.toBeInTheDocument()
    await expect.poll(() => stored(db)).toEqual({ at: null, precision: null })
  },
)

it('switches a recorded day to Month on its month, and saves a picked month', async () => {
  const { db } = await mount(WIDE, { before: atElevenOnSep24 })
  await recordedRow().click()
  const date = editor(RECORDED_HEADER)
  await date.getByRole('radio', { name: MONTH_LABEL }).click()
  await expect.element(monthCell(2026, 9)).toHaveAttribute('aria-selected', 'true')
  await monthCell(2026, 3).click()
  await pressOutside()
  await expect
    .poll(() => stored(db))
    .toEqual({ at: '2026-03-01T00:00:00.000Z', precision: 'month' })
})

const addDetail = () => attributes().getByRole('button', { name: ADD_DETAIL, exact: true })
const addMenuItem = (label: string) => page.getByRole('menuitem', { name: label, exact: true })
const nameField = (label: string) => editor(label).getByRole('textbox', { name: NAME_LABEL })
const edited = (analytics: ReturnType<typeof recordingAnalytics>) =>
  sent(analytics, 'recording_details_edited').map((send) => send.props)

const modeButton = () =>
  editor(KEY).getByRole('button', { name: new RegExp(`${PART_MODE_LABELS[0]}$`) })

it('adds a key and a mode from Add Detail, which then offers only Source', async () => {
  const { db, analytics } = await mount()
  expect(row(KEY).query()).toBeNull()
  await addDetail().click()
  await expect.element(addMenuItem(SOURCE_LABEL)).toBeVisible()
  await addMenuItem(KEY).click()
  await editor(KEY)
    .getByRole('option', { name: spokenKey('D'), exact: true })
    .click()
  expect(editor(KEY).getByRole('button', { name: ADD_PART_MODE }).query()).toBeNull()
  await modeButton().click()
  await page.getByRole('option', { name: 'major', exact: true }).click()
  await pressOutside()
  await expect.element(editor(KEY)).not.toBeInTheDocument()
  await expect.element(row(KEY, 'D major')).toHaveFocus()
  const recording = await db.recordings.get('rA')
  expect({ key: recording?.key, mode: recording?.mode }).toEqual({ key: 'D', mode: 'major' })
  await expect
    .poll(() => edited(analytics))
    .toEqual([{ fields_changed: ['key'], origin: 'recorded', recording_id: 'rA' }])
  await addDetail().click()
  await expect.element(addMenuItem(SOURCE_LABEL)).toBeVisible()
  expect(addMenuItem(KEY).query()).toBeNull()
})

it('discards a picked key and mode on Escape', async () => {
  const { db, analytics } = await mount(WIDE, {
    before: (db) => db.recordings.update('rA', { key: 'A' }),
  })
  await row(KEY, 'A').click()
  await editor(KEY)
    .getByRole('option', { name: spokenKey('D'), exact: true })
    .click()
  await modeButton().click()
  await page.getByRole('option', { name: 'major', exact: true }).click()
  await userEvent.keyboard('{Escape}')
  await expect.element(editor(KEY)).not.toBeInTheDocument()
  await expect.element(row(KEY, 'A')).toBeVisible()
  const recording = await db.recordings.get('rA')
  expect({ key: recording?.key, mode: recording?.mode ?? null }).toEqual({ key: 'A', mode: null })
  expect(edited(analytics)).toEqual([])
})

it('reports a mode change as a key change', async () => {
  const { db, analytics } = await mount(WIDE, {
    before: (db) => db.recordings.update('rA', { key: 'D', mode: 'major' }),
  })
  await row(KEY, 'D major').click()
  await modeButton().click()
  await page.getByRole('option', { name: 'dorian', exact: true }).click()
  await pressOutside()
  await expect.element(row(KEY, 'D dorian')).toBeVisible()
  expect((await db.recordings.get('rA'))?.mode).toBe('dorian')
  expect(edited(analytics)).toEqual([
    { fields_changed: ['key'], origin: 'recorded', recording_id: 'rA' },
  ])
})

it.each([
  {
    case: 'saves the source and its link on a press outside',
    close: pressOutside,
    saved: { source_name: 'Slippery-Hill', source_url: 'slippery-hill.com/x' },
  },
  {
    case: 'discards the source on Escape',
    close: () => userEvent.keyboard('{Escape}'),
    saved: { source_name: null, source_url: null },
  },
])('$case', async ({ close, saved }) => {
  const { db, analytics } = await mount()
  await addDetail().click()
  await addMenuItem(SOURCE_LABEL).click()
  await editor(SOURCE_LABEL).getByRole('combobox', { name: SOURCE_LABEL }).fill('Slippery-Hill')
  await editor(SOURCE_LABEL).getByRole('textbox', { name: LINK_LABEL }).fill('slippery-hill.com/x')
  await close()
  await expect.element(editor(SOURCE_LABEL)).not.toBeInTheDocument()
  const recording = await db.recordings.get('rA')
  expect({ source_name: recording?.source_name, source_url: recording?.source_url }).toEqual(saved)
  expect(edited(analytics)).toEqual(
    saved.source_name
      ? [{ fields_changed: ['source', 'source_link'], origin: 'recorded', recording_id: 'rA' }]
      : [],
  )
})

it.each([
  { case: 'with a link', url: 'https://www.slippery-hill.com/x', opens: true },
  { case: 'without a link', url: null, opens: false },
])('the Source row opens its page only $case', async ({ url, opens }) => {
  const open = vi.spyOn(window, 'open').mockReturnValue(null)
  await mount(WIDE, {
    before: (db) => db.recordings.update('rA', { source_name: 'Slippery-Hill', source_url: url }),
  })
  await expect.element(row(SOURCE_LABEL, 'Slippery-Hill')).toBeVisible()
  const opener = attributes().getByRole('button', { name: openSourceLabel('Slippery-Hill') })
  if (!opens) {
    expect(opener.query()).toBeNull()
    return
  }
  await opener.click()
  expect(open).toHaveBeenCalledWith(url, '_blank', 'noopener,noreferrer')
  expect(editor(SOURCE_LABEL).query()).toBeNull()
})

it('edits the players as names, and saves them as the editor closes', async () => {
  const { db, analytics } = await mount()
  await row(PLAYERS_LABEL, NOT_SET).click()
  await expect.element(nameField(PLAYERS_LABEL)).toHaveFocus()
  // The second name is still typed, not added, as the editor closes.
  await userEvent.keyboard('Bruce Molsky{Enter}Rayna Gellert')
  await pressOutside()
  await expect.element(editor(PLAYERS_LABEL)).not.toBeInTheDocument()
  await expect.element(row(PLAYERS_LABEL, 'Bruce Molsky, Rayna Gellert')).toBeVisible()
  expect((await db.recordings.get('rA'))?.player_names).toEqual(['Bruce Molsky', 'Rayna Gellert'])
  expect(edited(analytics)).toEqual([
    { fields_changed: ['players'], origin: 'recorded', recording_id: 'rA' },
  ])
})

it.each([
  ['popover', WIDE],
  ['sheet', PHONE],
] as const)('renames a player everywhere from the Players %s', async (_surface, frame) => {
  const { db, analytics } = await mount(frame, {
    before: async (db) => {
      await db.recordings.update('rA', { player_names: ['Bruce Molsky'] })
      await db.recordings.put(recordingRow('rB', { player_names: ['Bruce Molsky'] }))
    },
  })
  if (frame === PHONE) await page.getByRole('tab', { name: DETAILS, exact: true }).click()
  await page.getByRole('button', { name: `${PLAYERS_LABEL}, Bruce Molsky`, exact: true }).click()
  await editor(PLAYERS_LABEL).getByRole('button', { name: 'Bruce Molsky', exact: true }).click()
  const rename = page.getByRole('dialog', { name: renameTitle('Bruce Molsky') })
  await rename.getByRole('textbox', { name: NAME_LABEL }).fill('Bruce Molskey')
  // Return in the field is the rename's default action, Change Everywhere.
  await userEvent.keyboard('{Enter}')
  await expect.element(rename).not.toBeInTheDocument()
  await expect.element(editor(PLAYERS_LABEL)).toBeVisible()
  await expect
    .poll(async () => (await db.recordings.get('rB'))?.player_names)
    .toEqual(['Bruce Molskey'])
  expect(sent(analytics, 'name_renamed')).toEqual([
    { name: 'name_renamed', props: { scope: 'everywhere', field: 'players' } },
  ])
  if (frame === PHONE) await editor(PLAYERS_LABEL).getByRole('button', { name: DONE }).click()
  else await pressOutside()
  await expect.element(editor(PLAYERS_LABEL)).not.toBeInTheDocument()
  await expect
    .element(page.getByRole('button', { name: `${PLAYERS_LABEL}, Bruce Molskey`, exact: true }))
    .toBeVisible()
  expect((await db.recordings.get('rA'))?.player_names).toEqual(['Bruce Molskey'])
})

it.each([
  ['wide page', WIDE],
  ['Details tab', PHONE],
] as const)('ends the %s with the day added as text, not a row', async (_layout, frame) => {
  const { db } = await mount(frame)
  if (frame === PHONE) await page.getByRole('tab', { name: DETAILS, exact: true }).click()
  const shown = DATE_ADDED(addedDay((await db.recordings.get('rA'))!.added_at))
  await expect.element(page.getByText(shown, { exact: true })).toBeVisible()
  expect(page.getByRole('button', { name: /^Added/ }).query()).toBeNull()
})

it("shows the place, and a saved location's address under it", async () => {
  await mount(WIDE, {
    before: async (db) => {
      await db.places.put(placeRow('p1', 'The barn', { address: '12 Mill Rd, Galax, VA' }))
      await db.recordings.update('rA', { place_id: 'p1', place_lat: 36.66, place_lon: -80.92 })
    },
  })
  await expect.element(row(LOCATION_LABEL, 'The barn')).toBeVisible()
  await expect.element(attributes().getByText('12 Mill Rd, Galax, VA')).toBeVisible()
})

const drawnMap = () => attributes().element().querySelector('[data-location-map] > div')

const deviceFix = {
  place_name: '12 Mill Rd, Galax, VA',
  place_lat: 36.66,
  place_lon: -80.92,
  place_accuracy_m: 40,
  place_origin: 'device',
} as const

it('draws the map for a device fix the server named, on a wide page', async () => {
  await mount(WIDE, { before: (db) => db.recordings.update('rA', deviceFix), mapkit: {} })
  await expect.element(row(LOCATION_LABEL, deviceFix.place_name)).toBeVisible()
  await expect.poll(drawnMap).toBeTruthy()
})

it('draws the map for a device fix the server named, on the Details tab', async () => {
  await mount(PHONE, { before: (db) => db.recordings.update('rA', deviceFix), mapkit: {} })
  await page.getByRole('tab', { name: DETAILS, exact: true }).click()
  const details = page.getByRole('tabpanel', { name: DETAILS })
  await expect
    .element(details.getByRole('button', { name: `${LOCATION_LABEL}, ${deviceFix.place_name}` }))
    .toBeVisible()
  await expect.poll(() => details.element().querySelector('[data-location-map] > div')).toBeTruthy()
})

it('renames a linked saved location from the editor, and the Location row follows', async () => {
  const { db } = await mount(WIDE, {
    before: async (db) => {
      await db.places.put(placeRow('p1', 'The barn'))
      await db.recordings.update('rA', { place_id: 'p1' })
    },
  })
  await row(LOCATION_LABEL, 'The barn').click()
  await editor(LOCATION_LABEL).getByRole('button', { name: RENAME_THIS_LOCATION }).click()
  await editor(RENAME_THIS_LOCATION)
    .getByRole('textbox', { name: LOCATION_NAME_LABEL })
    .fill('Back barn')
  await userEvent.keyboard('{Enter}')
  await editor(LOCATION_LABEL).getByRole('button', { name: DONE, exact: true }).click()
  await expect.element(row(LOCATION_LABEL, 'Back barn')).toBeVisible()
  expect(await db.places.get('p1')).toMatchObject({ name: 'Back barn' })
})

const locationHeading = () => attributes().getByRole('heading', { name: LOCATION_LABEL })

it.each([
  { case: 'no place', place: false },
  { case: 'a place', place: true },
])('add location opens the location editor: $case', async ({ place }) => {
  await mount(WIDE, {
    before: async (db) => {
      if (!place) return
      await db.places.put(placeRow('p1', 'The barn', { address: '12 Mill Rd, Galax, VA' }))
      await db.recordings.update('rA', { place_id: 'p1', place_lat: 36.66, place_lon: -80.92 })
    },
    mapkit: {},
  })
  let opener: Locator
  if (place) {
    await expect.element(locationHeading()).toBeVisible()
    expect(attributes().getByRole('button', { name: ADD_LOCATION }).query()).toBeNull()
    // One button holds the whole box: the map, the place, and its address.
    opener = row(LOCATION_LABEL, 'The barn')
    await expect.poll(() => opener.element().querySelector('[data-location-map]')).toBeTruthy()
    await expect.element(opener.getByText('12 Mill Rd, Galax, VA')).toBeVisible()
  } else {
    opener = attributes().getByRole('button', { name: ADD_LOCATION })
    await expect.element(opener).toBeVisible()
    // A heading shows only over content.
    expect(locationHeading().query()).toBeNull()
  }
  await opener.click()
  await expect
    .element(editor(LOCATION_LABEL).getByRole('searchbox', { name: FIND_A_PLACE }))
    .toBeVisible()
  await userEvent.keyboard('{Escape}')
  await expect.element(editor(LOCATION_LABEL)).not.toBeInTheDocument()
})

it('clears the place from the location box, and saves on Done', async () => {
  const { db, analytics } = await mount(WIDE, {
    before: (db) =>
      db.recordings.update('rA', {
        place_name: 'Galax, VA',
        place_lat: 36.66,
        place_lon: -80.92,
      }),
    mapkit: {},
  })
  await row(LOCATION_LABEL, 'Galax, VA').click()
  const sheet = editor(LOCATION_LABEL)
  await sheet.getByRole('button', { name: CLEAR_LOCATION }).click()
  await sheet.getByRole('button', { name: DONE, exact: true }).click()
  await expect.element(attributes().getByRole('button', { name: ADD_LOCATION })).toBeVisible()
  await expect.poll(async () => (await db.recordings.get('rA'))?.place_lat).toBeNull()
  await expect
    .poll(() => sent(analytics, 'recording_location_cleared'))
    .toEqual([{ name: 'recording_location_cleared', props: { recording_id: 'rA' } }])
})

it('Notes keeps line breaks', async () => {
  const { db } = await mount()
  await attributes().getByRole('textbox', { name: NOTES_LABEL }).click()
  await userEvent.keyboard('Tune the A down{Enter}Watch the B part')
  await expect
    .poll(async () => (await db.recordings.get('rA'))?.notes)
    .toBe('Tune the A down\nWatch the B part')
})

it.each([
  {
    opener: LINK_TO_TUNE,
    before: (db: CrosstuneDb) => db.recordings.update('rA', { tune_id: null }),
    save: async () => {
      const picker = editor(LINKED_TUNE_LABEL)
      await picker.getByRole('searchbox', { name: SEARCH_TUNES }).fill('Old Joe')
      await picker.getByRole('row', { name: linkToTuneName('Old Joe Clark'), exact: true }).click()
    },
    saved: () => row(LINKED_TUNE_LABEL, 'Old Joe Clark'),
  },
  {
    opener: `${LINKED_TUNE_LABEL}, Old Joe Clark`,
    before: async () => {},
    save: () => editor(LINKED_TUNE_LABEL).getByRole('button', { name: REMOVE_FROM_TUNE }).click(),
    saved: () => attributes().getByRole('button', { name: LINK_TO_TUNE }),
  },
  {
    opener: ADD_LOCATION,
    before: (db: CrosstuneDb) => db.places.put(placeRow('p1', 'The barn')),
    save: async () => {
      const sheet = editor(LOCATION_LABEL)
      await sheet.getByRole('option', { name: pickLocationName('The barn'), exact: true }).click()
      await sheet.getByRole('button', { name: DONE, exact: true }).click()
    },
    saved: () => row(LOCATION_LABEL, 'The barn'),
  },
])('a save from $opener moves focus to what replaces the button', async (table) => {
  await mount(WIDE, { before: table.before })
  await attributes().getByRole('button', { name: table.opener }).click()
  await table.save()
  await expect.element(table.saved()).toHaveFocus()
  expect(attributes().getByRole('button', { name: table.opener }).query()).toBeNull()
})

it.each([
  ['Learned On on the tune page', TUNE_PATH, DETAIL_LABELS.learned_on, null],
  ['Recorded on Day', recordingPath(TUNE_PATH, 'rA'), RECORDED_HEADER, DAY_LABEL],
  ['Recorded on Month', recordingPath(TUNE_PATH, 'rA'), RECORDED_HEADER, MONTH_LABEL],
  ['Recorded on Year', recordingPath(TUNE_PATH, 'rA'), RECORDED_HEADER, YEAR_LABEL],
] as const)('opens %s on a phone tall enough to show Clear Date', async (_, path, label, view) => {
  const db = openTestDb()
  await seed(db)
  await db.user_tunes.update('u-t1', { learned_on: '2024-03-05' })
  await atElevenOnSep24(db)
  await renderApp({
    path,
    db,
    frame: PHONE,
    density: 'touch',
    playbackEngine: fakePlaybackEngine(),
  })
  if (path !== TUNE_PATH) await page.getByRole('tab', { name: DETAILS, exact: true }).click()
  await page.getByRole('button', { name: new RegExp(`^${label}, `) }).click()
  const sheet = editor(label)
  if (view) await sheet.getByRole('radio', { name: view }).click()
  const clear = sheet.getByRole('button', { name: CLEAR_DATE, exact: true })
  await expect.element(clear).toBeInTheDocument()
  // The sheet rises into place, so its rest is where it stops moving.
  const bottom = () => clear.element().getBoundingClientRect().bottom
  let last = Number.NaN
  await expect
    .poll(() => {
      const [was, now] = [last, bottom()]
      last = now
      return was === now
    })
    .toBe(true)
  expect(bottom()).toBeLessThanOrEqual(window.innerHeight)
})
