import { act } from '@testing-library/react'
import { page, userEvent } from 'vitest/browser'
import { beforeEach, expect, it, vi } from 'vitest'
import { META_RECORDINGS_FILTERS, setMeta } from '../../../db/meta'
import type { CrosstuneDb } from '../../../db/schema'
import { destination } from '../../../layout/destinations'
import { openTestDb } from '../../../test/db'
import { APPLE_LEGAL_LINK, APPLE_MAPS_MARK, type fakeMapKit } from '../../../test/fakeMapKit'
import { drag, dragDown } from '../../../test/gestures'
import { fakePlaybackEngine, fakePlayer } from '../../../test/providers'
import { PHONE, player, recordingPage, WIDE } from '../../../test/practice'
import {
  at,
  CLIFFTOP,
  heading,
  JALOPY,
  listView,
  MAP_ADDRESS,
  mapView,
  openPlace,
  panel,
  pin,
  rowIn,
  rowNames,
  seedPlaces,
  showRecordingsMap,
  views,
} from '../../../test/recordingsMap'
import { emulateReducedMotion } from '../../../test/reducedMotion'
import { recordingFile, recordingRow, tuneRow, userTuneRow } from '../../../test/rows'
import { tapAt } from '../../../test/tap'
import { CLOSE, DELETE } from '../../../ui/confirmCopy'
import { clearMapRegion } from '../../../ui/mapRegionSession'
import { clearOpenPlace } from '../../../ui/openPlaceSession'
import { DEFAULT_RECORDINGS_FILTERS } from '../recordingsFilters'
import { NOTHING_MATCHES } from '../../catalog/catalogCopy'
import { openTuneName, playName } from '../recordingNames'
import { goToLabel } from '../../quickFind/quickFindResults'
import { SELECT } from '../../selection/selectionCopy'
import { TUNE } from '../../tune/tunePageCopy'
import { RECORDINGS_FILTER_ROW } from '../RecordingsScreen'
import {
  EXPAND_PLACE_PANEL,
  NO_LOCATIONS_TITLE,
  NO_RECORDINGS_TITLE,
  SEARCH_RECORDINGS,
  withoutLocationLabel,
} from '../recordingsCopy'

const RECORDINGS = destination('recordings')
const TUNE_TITLE = "Soldier's Joy"
const LANDSCAPE = { width: 844, height: 390 }
/** An upright phone whose window an open keyboard makes short. */
const SHORT = { width: 390, height: 420 }
const SPLIT = { width: 820, height: 900 }

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
  clearMapRegion()
  clearOpenPlace()
})

const seed = () => seedPlaces(db)
const show = (options?: Parameters<typeof showRecordingsMap>[1]) => showRecordingsMap(db, options)

const handle = () => page.getByRole('button', { name: EXPAND_PLACE_PANEL })

it('keeps the place, its rows, and their scroll position after a recording and Back', async () => {
  await emulateReducedMotion()
  await seed()
  await db.recordings.bulkPut(
    Array.from({ length: 12 }, (_, index) =>
      recordingRow(`more-${index}`, {
        label: `More ${index}`,
        key: 'A',
        ...at(JALOPY, 40.68, -74),
      }),
    ),
  )
  const { router, address, seen } = await show({ path: RECORDINGS.root })
  await page.getByRole('searchbox', { name: SEARCH_RECORDINGS }).fill('more')
  const main = page.getByRole('main', { name: RECORDINGS.label })
  await expect.element(main.getByRole('row', { name: /^Porch jam/ })).not.toBeInTheDocument()
  const listed = rowNames(main)
  await mapView().click()
  await expect.poll(address).toBe(MAP_ADDRESS)
  await openPlace(JALOPY)
  expect(rowNames(panel(JALOPY))).toEqual(listed)
  const last = panel(JALOPY).getByRole('row').last()
  last.element().scrollIntoView()
  const topOfLast = () => last.element().getBoundingClientRect().top
  // Read as the press lands, since the click can scroll the row into reach first.
  let top = 0
  last.element().addEventListener(
    'click',
    () => {
      top = topOfLast()
    },
    { capture: true, once: true },
  )
  await last.click()
  await expect.element(recordingPage()).toBeVisible()
  await expect
    .poll(address)
    .toMatch(new RegExp(`^${RECORDINGS.root}/recording/more-\\d+\\?view=map$`))
  await act(() => router.navigate(-1))
  await expect.poll(address).toBe(MAP_ADDRESS)
  await expect.element(heading(JALOPY)).toBeVisible()
  expect(rowNames(panel(JALOPY))).toEqual(listed)
  expect(topOfLast()).toBeCloseTo(top, 0)
  expect(seen.maps).toHaveLength(1)
})

it("returns from a tune to the open place by the page's Back", async () => {
  await seed()
  await db.tunes.put(tuneRow('joy', TUNE_TITLE))
  await db.user_tunes.put(userTuneRow('u1', 'joy'))
  await db.recordings.update('r1', { tune_id: 'joy' })
  const { address } = await show()
  await openPlace(JALOPY)
  await panel(JALOPY)
    .getByRole('button', { name: openTuneName(TUNE_TITLE) })
    .click()
  await expect.poll(address).toBe(`${RECORDINGS.root}/joy?view=map`)
  await page
    .getByRole('main', { name: TUNE, exact: true })
    .getByRole('link', { name: new RegExp(RECORDINGS.label) })
    .click()
  await expect.poll(address).toBe(MAP_ADDRESS)
  await expect.element(rowIn(JALOPY, 'Porch jam')).toBeVisible()
})

it('opens the list at the recordings without a location, keeping the other filters', async () => {
  await seed()
  await setMeta(db, META_RECORDINGS_FILTERS, {
    ...DEFAULT_RECORDINGS_FILTERS,
    key: { kind: 'is', value: 'A' },
  })
  const { address } = await show()
  await page.getByRole('button', { name: withoutLocationLabel(1) }).click()
  await expect.poll(address).toBe(RECORDINGS.root)
  const main = page.getByRole('main', { name: RECORDINGS.label })
  await expect.element(main.getByRole('row', { name: /^Kitchen/ })).toBeVisible()
  expect(rowNames(main)).toHaveLength(1)
  await expect.element(main.getByRole('heading', { level: 1 })).toHaveFocus()
})

it('shows the map after a reload, and never puts a place in the address', async () => {
  await seed()
  const first = await show({ browserHistory: true })
  await openPlace(JALOPY)
  expect(window.location.pathname + window.location.search).toBe(MAP_ADDRESS)
  first.unmount()
  await show({ path: window.location.pathname + window.location.search })
  await expect.element(mapView()).toBeChecked()
  await expect.element(pin(CLIFFTOP)).toBeVisible()
})

it('has no List and Map control with no recordings', async () => {
  await show()
  await expect.element(page.getByRole('heading', { name: NO_RECORDINGS_TITLE })).toBeVisible()
  await expect.element(views()).not.toBeInTheDocument()
})

it('says that no recording has a location yet', async () => {
  await db.recordings.put(recordingRow('r1', { label: 'Kitchen' }))
  await show()
  await expect.element(page.getByRole('heading', { name: NO_LOCATIONS_TITLE })).toBeVisible()
  await listView().click()
  await expect
    .element(page.getByRole('heading', { name: NO_LOCATIONS_TITLE }))
    .not.toBeInTheDocument()
})

it('tells a search that matches nothing from one that matches no location', async () => {
  await seed()
  await show()
  const search = page.getByRole('searchbox', { name: SEARCH_RECORDINGS })
  await search.fill('nothing like this')
  await expect.element(page.getByRole('heading', { name: NOTHING_MATCHES })).toBeVisible()
  await search.fill('kitchen')
  await expect.element(page.getByRole('button', { name: withoutLocationLabel(1) })).toBeVisible()
  await expect.element(page.getByRole('heading', { name: NOTHING_MATCHES })).not.toBeInTheDocument()
  await expect
    .element(page.getByRole('heading', { name: NO_LOCATIONS_TITLE }))
    .not.toBeInTheDocument()
})

it.each([
  ['nothing', 'camp nowhere'],
  ['only a recording with no location', 'kitchen'],
])('stays still when a sync brings the first pin to a search that matched %s', async (_, query) => {
  await emulateReducedMotion()
  await seed()
  const { seen } = await show()
  await expect.element(pin(CLIFFTOP)).toBeVisible()
  const before = seen.maps.at(-1)!.region
  await page.getByRole('searchbox', { name: SEARCH_RECORDINGS }).fill(query)
  await expect.element(pin(CLIFFTOP)).not.toBeInTheDocument()
  await db.recordings.put(recordingRow('far', { label: query, ...at('Dublin', 53.35, -6.26) }))
  await expect.element(pin('Dublin')).toBeInTheDocument()
  expect(seen.maps.at(-1)!.region).toEqual(before)
})

it.each<[string, (fake: ReturnType<typeof fakeMapKit>) => unknown]>([
  ['its close button', () => panel(JALOPY).getByRole('button', { name: CLOSE }).click()],
  ['Escape', () => userEvent.keyboard('{Escape}')],
  ['a tap on the empty map', ({ tapMap }) => act(() => tapMap())],
  ['a drag down past its low height', () => dragDown(handle(), 400)],
])('closes a place by %s, and puts focus on its pin', async (_, close) => {
  await seed()
  const fake = await show()
  await openPlace(JALOPY)
  await close(fake)
  await expect.element(panel(JALOPY)).not.toBeInTheDocument()
  await expect.element(pin(JALOPY)).toHaveFocus()
})

it('leaves focus in the search field when a search closes the place', async () => {
  await seed()
  await show()
  await openPlace(JALOPY)
  const search = page.getByRole('searchbox', { name: SEARCH_RECORDINGS })
  await search.fill('camp')
  await expect.element(panel(JALOPY)).not.toBeInTheDocument()
  await expect.element(search).toHaveFocus()
})

it('closes a place whose last recording is deleted, and puts focus on the title', async () => {
  await seed()
  await show()
  await openPlace(CLIFFTOP)
  await rowIn(CLIFFTOP, 'Camp tune').click({ button: 'right' })
  await page.getByRole('menuitem', { name: DELETE }).click()
  await page.getByRole('dialog').getByRole('button', { name: DELETE }).click()
  await expect.element(panel(CLIFFTOP)).not.toBeInTheDocument()
  await expect.element(page.getByRole('heading', { level: 1 })).toHaveFocus()
})

it('gives Escape to an open menu before the place', async () => {
  await seed()
  await show()
  await openPlace(JALOPY)
  await rowIn(JALOPY, 'Porch jam').click({ button: 'right' })
  await expect.element(page.getByRole('menu')).toBeVisible()
  await expect.element(page.getByRole('menuitem', { name: SELECT })).not.toBeInTheDocument()
  await userEvent.keyboard('{Escape}')
  await expect.element(page.getByRole('menu')).not.toBeInTheDocument()
  await expect.element(panel(JALOPY)).toBeVisible()
})

it('replaces the open place with another, and reports each one opened', async () => {
  await seed()
  const { analytics } = await show()
  await openPlace(JALOPY)
  await openPlace(CLIFFTOP)
  await expect.element(panel(JALOPY)).not.toBeInTheDocument()
  await expect.element(rowIn(CLIFFTOP, 'Camp tune')).toBeVisible()
  expect(analytics.sends().filter(({ name }) => name === 'recordings_place_opened')).toEqual([
    { name: 'recordings_place_opened', props: { recordings_count: '1-9' } },
    { name: 'recordings_place_opened', props: { recordings_count: '1-9' } },
  ])
})

it('reports a recording opened from a place as opened from the map', async () => {
  await seed()
  const { analytics } = await show()
  await openPlace(JALOPY)
  await rowIn(JALOPY, 'Porch jam').click()
  await expect
    .poll(() => analytics.sends().filter(({ name }) => name === 'recording_page_opened'))
    .toEqual([
      {
        name: 'recording_page_opened',
        props: expect.objectContaining({ source: 'recordings_map' }) as object,
      },
    ])
})

it.each<[string, () => Promise<unknown>, () => Promise<unknown>]>([
  ['a press', () => handle().click(), () => handle().click()],
  [
    'Enter',
    async () => {
      act(() => (handle().element() as HTMLElement).focus())
      await userEvent.keyboard('{Enter}')
    },
    () => userEvent.keyboard('{Enter}'),
  ],
  ['a drag', () => drag(handle(), 0, -300), () => dragDown(handle(), 200)],
])('makes the panel tall and low again by %s on its handle', async (_, up, down) => {
  await emulateReducedMotion()
  await seed()
  await show()
  await openPlace(JALOPY)
  await expect.element(handle()).toHaveAttribute('aria-expanded', 'false')
  await up()
  await expect.element(handle()).toHaveAttribute('aria-expanded', 'true')
  // A drag's lift has no click after it here, so React Aria ends the press a moment later.
  await expect.element(handle()).not.toHaveAttribute('data-pressed')
  await down()
  await expect.element(handle()).toHaveAttribute('aria-expanded', 'false')
})

it.each<[string, () => Promise<unknown>]>([
  [
    'the sidebar or tab bar',
    () => page.getByRole('navigation').getByRole('link', { name: RECORDINGS.label }).click(),
  ],
  ['its keyboard shortcut', () => userEvent.keyboard('gr')],
  [
    'Quick Find',
    async () => {
      await userEvent.keyboard('{ControlOrMeta>}k{/ControlOrMeta}')
      const command = goToLabel(RECORDINGS.label)
      await page.getByRole('option', { name: new RegExp(`^${command}`) }).click()
    },
  ],
])('returns to the map from a recording when Recordings is chosen by %s', async (_, choose) => {
  await seed()
  const { address } = await show({ density: 'pointer' })
  await openPlace(JALOPY)
  await rowIn(JALOPY, 'Porch jam').click()
  await expect.element(recordingPage()).toBeVisible()
  await expect.poll(address).toBe(`${RECORDINGS.root}/recording/r1?view=map`)
  await choose()
  await expect.poll(address).toBe(MAP_ADDRESS)
  await expect.element(heading(JALOPY)).toBeVisible()
})

it('answers a key on the handle after a drag', async () => {
  await emulateReducedMotion()
  await seed()
  await show()
  await openPlace(JALOPY)
  await drag(handle(), 0, -300)
  await expect.element(handle()).toHaveAttribute('aria-expanded', 'true')
  await expect.element(handle()).not.toHaveAttribute('data-pressed')
  act(() => (handle().element() as HTMLElement).focus())
  await userEvent.keyboard('{Enter}')
  await expect.element(handle()).toHaveAttribute('aria-expanded', 'false')
})

it('leaves focus in the search field when a search narrows a place whose pin was pressed again', async () => {
  await seed()
  await show()
  await openPlace(JALOPY)
  await openPlace(JALOPY)
  const search = page.getByRole('searchbox', { name: SEARCH_RECORDINGS })
  await search.fill('porch')
  await expect.element(rowIn(JALOPY, 'Second set')).not.toBeInTheDocument()
  await expect.element(rowIn(JALOPY, 'Porch jam')).toBeVisible()
  await expect.element(search).toHaveFocus()
})

it('says that nothing matches, and starts no map, when a filter matches nothing', async () => {
  await db.recordings.put(recordingRow('r1', { label: 'Kitchen', key: 'A' }))
  // Loads the map's code, so a map that starts below starts at once.
  const before = await show()
  await expect.element(page.getByRole('heading', { name: NO_LOCATIONS_TITLE })).toBeVisible()
  await expect.poll(() => before.seen.maps.length).toBe(1)
  await before.unmount()
  await setMeta(db, META_RECORDINGS_FILTERS, {
    ...DEFAULT_RECORDINGS_FILTERS,
    key: { kind: 'is', value: 'G' },
  })
  const { load } = await show()
  await expect.element(page.getByRole('heading', { name: NOTHING_MATCHES })).toBeVisible()
  await expect
    .element(page.getByRole('heading', { name: NO_LOCATIONS_TITLE }))
    .not.toBeInTheDocument()
  expect(load).not.toHaveBeenCalled()
})

it('plays a row of a place as played from the map', async () => {
  await seed()
  await db.recording_files.put(
    recordingFile('r1', { local_state: 'uploaded', blob: new Blob(['audio']) }),
  )
  const player = fakePlayer()
  await show({ player })
  await openPlace(JALOPY)
  await rowIn(JALOPY, 'Porch jam')
    .getByRole('button', { name: playName('Porch jam'), exact: true })
    .click()
  await expect
    .poll(() =>
      vi.mocked(player.play).mock.calls.map(([, options]) => options?.origin?.report?.source),
    )
    .toEqual(['recordings_map'])
})

it('keeps the place and the map through a wide window and back', async () => {
  await seed()
  const { seen } = await show()
  await openPlace(JALOPY)
  await page.viewport(WIDE.width, WIDE.height)
  await expect.element(rowIn(JALOPY, 'Porch jam')).toBeVisible()
  await expect.element(handle()).not.toBeInTheDocument()
  await expect.element(pin(CLIFFTOP)).toBeVisible()
  await page.viewport(PHONE.width, PHONE.height)
  await expect.element(handle()).toBeVisible()
  await expect.element(rowIn(JALOPY, 'Porch jam')).toBeVisible()
  await expect.element(pin(CLIFFTOP)).toBeInTheDocument()
  expect(seen.maps).toHaveLength(1)
})

it('keeps a panel low when its place gets a name', async () => {
  await emulateReducedMotion()
  await seed()
  await show({ frame: SHORT })
  await openPlace(JALOPY)
  await expect.element(handle()).toHaveAttribute('aria-expanded', 'true')
  await handle().click()
  await expect.element(handle()).toHaveAttribute('aria-expanded', 'false')
  const named = 'Back Room'
  await act(async () => {
    await db.recordings.where('id').anyOf(['r1', 'r2', 'r3']).modify({ place_name: named })
  })
  await expect.element(rowIn(named, 'Porch jam')).toBeInTheDocument()
  // The panel would grow from its rows' next measurement.
  await new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)))
  await expect.element(handle()).toHaveAttribute('aria-expanded', 'false')
})

/** Whether a press anywhere on the element reaches it. */
const isUncovered = (element: Element) => {
  const { left, right, top, bottom } = element.getBoundingClientRect()
  return [left + 1, (left + right) / 2, right - 1].every((x) =>
    [top + 1, (top + bottom) / 2, bottom - 1].every(
      (y) => document.elementFromPoint(x, y) === element,
    ),
  )
}

const expectAppleMarkInReach = async () => {
  const mark = page.getByRole('img', { name: APPLE_MAPS_MARK })
  const legal = page.getByRole('link', { name: APPLE_LEGAL_LINK })
  legal.element().scrollIntoView({ block: 'nearest' })
  await expect.poll(() => isUncovered(mark.element())).toBe(true)
  await expect.poll(() => isUncovered(legal.element())).toBe(true)
}

it.each([
  ['a phone', PHONE, { hasPanel: true }],
  ['one wide column', SPLIT, { hasPanel: true }],
  ['a phone on its side', LANDSCAPE, { hasPanel: false }],
])("keeps Apple's mark and Legal link in reach on %s", async (_, frame, { hasPanel }) => {
  await emulateReducedMotion()
  await seed()
  await show({ frame })
  await expect.element(pin(JALOPY)).toBeInTheDocument()
  await expectAppleMarkInReach()
  await openPlace(JALOPY)
  await expectAppleMarkInReach()
  expect(handle().elements()).toHaveLength(hasPanel ? 1 : 0)
  for (const button of handle().elements()) await userEvent.click(button)
  await expectAppleMarkInReach()
})

it("keeps Apple's mark and Legal link in reach while selecting beside the map with the player on", async () => {
  await emulateReducedMotion()
  await seed()
  await db.recording_files.put(
    recordingFile('r5', {
      blob: new Blob(['x'], { type: 'audio/mp4' }),
      local_duration_ms: 60_000,
    }),
  )
  await show({ frame: LANDSCAPE, playbackEngine: fakePlaybackEngine() })
  const row = page.getByRole('row', { name: /^Kitchen/ })
  await expect.element(pin(JALOPY)).toBeInTheDocument()
  await row.getByRole('button', { name: playName('Kitchen'), exact: true }).click()
  await expect.element(player()).toBeVisible()
  row.element().scrollIntoView({ block: 'center' })
  await row.click({ button: 'right', position: { x: 20, y: 10 } })
  await page.getByRole('menuitem', { name: SELECT }).click()
  await expect.element(row).toHaveAttribute('aria-selected', 'true')
  await expect.element(player()).toBeVisible()
  await expectAppleMarkInReach()
})

it('closes a place from its tall panel, which covers the controls of the map', async () => {
  await seed()
  await show()
  await openPlace(JALOPY)
  await handle().click()
  await expect.element(handle()).toHaveAttribute('aria-expanded', 'true')
  await panel(JALOPY).getByRole('button', { name: CLOSE }).click()
  await expect.element(panel(JALOPY)).not.toBeInTheDocument()
})

it('keeps one title, focus on the control, and the scroll of the list between List and Map', async () => {
  await emulateReducedMotion()
  await seed()
  await db.recordings.bulkPut(
    Array.from({ length: 20 }, (_, index) =>
      recordingRow(`more-${index}`, { label: `More ${index}` }),
    ),
  )
  await show({ path: RECORDINGS.root })
  const main = page.getByRole('main', { name: RECORDINGS.label })
  const title = main.getByRole('heading', { level: 1 })
  const scroller = main.element().closest<HTMLElement>('[data-pane-scroller]')!
  await expect.element(main.getByRole('row', { name: /^More 7/ })).toBeInTheDocument()
  // As far as the list scrolls with the control still in reach.
  const offset = 30
  scroller.scrollTop = offset
  await expect.poll(() => scroller.scrollTop).toBe(offset)

  await mapView().click()
  await expect.element(pin(JALOPY)).toBeVisible()
  await expect.element(mapView()).toHaveFocus()
  await expect.element(title).toHaveTextContent(RECORDINGS.label)
  expect(title.elements()).toHaveLength(1)

  await listView().click()
  await expect.element(main.getByRole('row', { name: /^More 7/ })).toBeInTheDocument()
  await expect.element(listView()).toHaveFocus()
  await expect.element(title).toHaveTextContent(RECORDINGS.label)
  expect(title.elements()).toHaveLength(1)
  await expect.poll(() => scroller.scrollTop).toBe(offset)

  await mapView().click()
  await main.getByRole('button', { name: withoutLocationLabel(22) }).click()
  await expect.element(main.getByRole('row', { name: /^More 7/ })).toBeInTheDocument()
  await expect.poll(() => scroller.scrollTop).toBe(0)
})

it('gives List and Map a full touch target below the pinned search field', async () => {
  await seed()
  await show({ path: RECORDINGS.root })
  await expect.element(mapView()).toBeVisible()
  const { left, width } = mapView().element().getBoundingClientRect()
  const x = left + width / 2
  const { top } = views().element().getBoundingClientRect()
  const hits = (y: number) => mapView().element().contains(document.elementFromPoint(x, y))
  expect([top + 1, top + 22, top + 43].map(hits)).toEqual([true, true, true])
  // A pressed control shrinks a little, so the last point of any area lifts outside it.
  await tapAt({ x, y: top + 42 })
  await expect.element(mapView()).toBeChecked()
})

it('leaves the capsule of a set filter all of its touch target under List and Map', async () => {
  await seed()
  await setMeta(db, META_RECORDINGS_FILTERS, {
    ...DEFAULT_RECORDINGS_FILTERS,
    key: { kind: 'is', value: 'A' },
  })
  await show({ path: `${RECORDINGS.root}?view=map` })
  const capsule = page
    .getByRole('group', { name: RECORDINGS_FILTER_ROW })
    .getByRole('button')
    .first()
  await expect.element(capsule).toBeVisible()
  const box = capsule.element().getBoundingClientRect()
  const x = box.left + box.width / 2
  // The capsule is drawn shorter than its target, which reaches as far above it as below.
  await tapAt({ x, y: (box.top + box.bottom) / 2 - 21 })
  await expect.element(capsule).not.toBeInTheDocument()
  await expect.element(mapView()).toBeChecked()
})
