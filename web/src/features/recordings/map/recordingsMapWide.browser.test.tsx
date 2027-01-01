import { act } from '@testing-library/react'
import { page, userEvent } from 'vitest/browser'
import { beforeEach, expect, it } from 'vitest'
import type { CrosstuneDb } from '../../../db/schema'
import { destination } from '../../../layout/destinations'
import { openTestDb } from '../../../test/db'
import { fakeGeolocationForTest } from '../../../test/fakeGeolocation'
import { fakeLocationPermissionForTest } from '../../../test/fakeLocationPermission'
import { PHONE, player, WIDE } from '../../../test/practice'
import { fakePlaybackEngine } from '../../../test/providers'
import {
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
import { RECORDING } from '../../../text/format'
import { CLOSE } from '../../../ui/confirmCopy'
import { clearMapRegion } from '../../../ui/mapRegionSession'
import { MORE_ACTIONS } from '../../../ui/menuCopy'
import { clearOpenPlace } from '../../../ui/openPlaceSession'
import { SORT_CONTROL_LEAD } from '../../../ui/sortCopy'
import { NOTHING_MATCHES } from '../../catalog/catalogCopy'
import { NOW_PLAYING } from '../../player/fullPlayerCopy'
import { SELECT } from '../../selection/selectionCopy'
import { TUNE } from '../../tune/tunePageCopy'
import { DROP_TO_IMPORT } from '../DropOverlay'
import { openTuneName, playName } from '../recordingNames'
import {
  MAP_VIEW,
  NO_LOCATIONS_TITLE,
  SEARCH_RECORDINGS,
  SHOW_MY_LOCATION,
  withoutLocationLabel,
} from '../recordingsCopy'

const RECORDINGS = destination('recordings')
const TUNE_TITLE = "Soldier's Joy"

let db: CrosstuneDb

beforeEach(async () => {
  db = openTestDb()
  clearMapRegion()
  clearOpenPlace()
  await seedPlaces(db)
  await db.tunes.put(tuneRow('joy', TUNE_TITLE))
  await db.user_tunes.put(userTuneRow('u1', 'joy'))
  await db.recordings.update('r1', { tune_id: 'joy' })
})

async function show(
  path: string = MAP_ADDRESS,
  options: Parameters<typeof showRecordingsMap>[1] = {},
) {
  await emulateReducedMotion()
  return showRecordingsMap(db, { path, frame: WIDE, density: 'pointer', ...options })
}

const listColumn = () => page.getByRole('region', { name: RECORDINGS.label, exact: true })
const mapMain = () => page.getByRole('main', { name: MAP_VIEW, exact: true })
const listRow = (name: string) => listColumn().getByRole('row', { name: new RegExp(`^${name}`) })
const close = (main: string) =>
  page.getByRole('main', { name: main, exact: true }).getByRole('button', { name: CLOSE })
const recordingMain = () => page.getByRole('main', { name: RECORDING, exact: true })
const tuneMain = () => page.getByRole('main', { name: TUNE, exact: true })
const pageTitle = (main: ReturnType<typeof tuneMain>) => main.getByRole('heading', { level: 1 })
const scroller = () => listColumn().element().closest<HTMLElement>('[data-pane-scroller]')!

/** The two pages that can cover the map, each opened from a row in `rows`. */
const PAGES: [string, string, (rows: ReturnType<typeof listColumn>) => Promise<void>][] = [
  [
    'a recording',
    RECORDING,
    (rows) => rows.getByRole('row', { name: /^Porch jam/ }).click({ position: { x: 20, y: 10 } }),
  ],
  ['a tune', TUNE, (rows) => rows.getByRole('button', { name: openTuneName(TUNE_TITLE) }).click()],
]

it('shows a place where the list was, and brings the list back where it was', async () => {
  await db.recordings.bulkPut(
    Array.from({ length: 30 }, (_, index) =>
      recordingRow(`more-${index}`, { label: `More ${index}` }),
    ),
  )
  await show()
  await expect.element(mapMain().getByRole('button', { name: /^Clifftop, / })).toBeVisible()
  await expect.element(listRow('More 7')).toBeInTheDocument()
  const delivered = new Promise((resolve) =>
    scroller().addEventListener('scroll', resolve, { once: true }),
  )
  scroller().scrollTop = 600
  await delivered

  await openPlace(JALOPY)
  expect(rowNames(listColumn())).toHaveLength(3)
  await expect.element(heading(JALOPY)).toBeInViewport()
  await expect
    .element(panel(JALOPY).getByRole('button', { name: new RegExp(`^${SORT_CONTROL_LEAD} `) }))
    .toBeVisible()

  await panel(JALOPY).getByRole('button', { name: CLOSE }).click()
  await expect.element(panel(JALOPY)).not.toBeInTheDocument()
  await expect.element(pin(JALOPY)).toHaveFocus()
  expect(scroller().scrollTop).toBe(600)
})

it.each(PAGES)('closes %s only where it opened from the map', async (_, main, open) => {
  const { address } = await show(RECORDINGS.root)
  await open(listColumn())
  await expect.element(pageTitle(page.getByRole('main', { name: main, exact: true }))).toBeVisible()
  expect(close(main).query()).toBeNull()

  await mapView().click()
  await expect.poll(address).toBe(MAP_ADDRESS)
  await openPlace(JALOPY)
  await open(panel(JALOPY))
  await expect.element(close(main)).toBeVisible()
  await listView().click()
  await expect.element(close(main)).not.toBeInTheDocument()
  await expect.element(page.getByRole('main', { name: main, exact: true })).toBeVisible()
})

it.each(
  PAGES.flatMap(([name, main, open]) =>
    (['Close', 'the browser'] as const).map((way) => [name, way, main, open] as const),
  ),
)('returns from %s to the same map and place by %s', async (_, way, main, open) => {
  const { router, seen, address, moveMap } = await show()
  await openPlace(JALOPY)
  act(() => moveMap(39, -77))
  await open(panel(JALOPY))
  await expect.element(close(main)).toBeVisible()
  await expect.element(mapMain()).not.toBeInTheDocument()
  await expect.element(rowIn(JALOPY, 'Second set')).toBeVisible()

  if (way === 'Close') await close(main).click()
  else await act(() => router.navigate(-1))
  await expect.poll(address).toBe(MAP_ADDRESS)
  await expect.element(mapMain()).toBeVisible()
  await expect.element(rowIn(JALOPY, 'Second set')).toBeVisible()
  // A recording's page draws a small map of its own, which goes with the page.
  expect(seen.maps.filter((map) => !map.destroyed)).toEqual([seen.maps[0]])
  expect(seen.maps[0]!.region.center.latitude).toBeCloseTo(39, 6)
})

it('returns from a recording to the tune it opened from, then to the map', async () => {
  const { address } = await show()
  await openPlace(JALOPY)
  await panel(JALOPY)
    .getByRole('button', { name: openTuneName(TUNE_TITLE) })
    .click()
  await tuneMain()
    .getByRole('row', { name: /^Porch jam/ })
    .click({ position: { x: 20, y: 10 } })
  await expect.element(close(RECORDING)).toBeVisible()
  await close(RECORDING).click()
  await expect.poll(address).toBe(`${RECORDINGS.root}/joy?view=map`)
  await close(TUNE).click()
  await expect.poll(address).toBe(MAP_ADDRESS)
  await expect.element(mapMain()).toBeVisible()
})

it('steps back through two recordings opened in a row, then to the map', async () => {
  const { router, address } = await show()
  await openPlace(JALOPY)
  await rowIn(JALOPY, 'Second set').click()
  await expect.element(recordingMain()).toBeVisible()
  await expect.poll(address).toBe(`${RECORDINGS.root}/recording/r2?view=map`)
  await rowIn(JALOPY, 'Last call').click()
  await expect.poll(address).toBe(`${RECORDINGS.root}/recording/r3?view=map`)
  await act(() => router.navigate(-1))
  await expect.poll(address).toBe(`${RECORDINGS.root}/recording/r2?view=map`)
  await expect.element(pageTitle(recordingMain())).toHaveTextContent('Second set')
  await act(() => router.navigate(-1))
  await expect.poll(address).toBe(MAP_ADDRESS)
  await expect.element(mapMain()).toBeVisible()
})

it('keeps the map under a tune whose title is pressed in the player', async () => {
  await db.recording_files.put(
    recordingFile('r1', {
      blob: new Blob(['x'], { type: 'audio/mp4' }),
      local_duration_ms: 60_000,
    }),
  )
  const { router, address } = await show(MAP_ADDRESS, { playbackEngine: fakePlaybackEngine() })
  await openPlace(JALOPY)
  await rowIn(JALOPY, 'Porch jam')
    .getByRole('button', { name: playName('Porch jam'), exact: true })
    .click()
  await panel(JALOPY)
    .getByRole('button', { name: openTuneName(TUNE_TITLE) })
    .click()
  await expect.element(close(TUNE)).toBeVisible()
  await player().getByRole('button', { name: NOW_PLAYING, exact: true }).click()
  await page.getByRole('link', { name: 'Porch jam', exact: true }).click()
  await expect.poll(() => router.state.historyAction).toBe('REPLACE')
  expect(address()).toBe(`${RECORDINGS.root}/joy?view=map`)
  await close(TUNE).click()
  await expect.poll(address).toBe(MAP_ADDRESS)
})

it('closes a place by Escape onto its pin in the other column', async () => {
  await show()
  await openPlace(JALOPY)
  await userEvent.keyboard('{Escape}')
  await expect.element(panel(JALOPY)).not.toBeInTheDocument()
  await expect.element(listRow('Kitchen')).toBeVisible()
  await expect.element(mapMain().getByRole('button', { name: /^Jalopy Theatre, / })).toHaveFocus()
})

it('moves to a position that was found under a page once the map shows again', async () => {
  fakeLocationPermissionForTest('granted')
  const geolocation = fakeGeolocationForTest()
  const { router, seen } = await show()
  await openPlace(JALOPY)
  await mapMain().getByRole('button', { name: SHOW_MY_LOCATION }).click()
  await rowIn(JALOPY, 'Second set').click()
  await expect.element(recordingMain()).toBeVisible()
  await expect.element(mapMain()).not.toBeInTheDocument()
  act(() => geolocation.find(53.35, -6.26))
  await act(() => router.navigate(-1))
  await expect.element(mapMain()).toBeVisible()
  await expect.poll(() => seen.maps[0]!.region.center.latitude).toBeCloseTo(53.35, 1)
})

it('takes files on the list and none on the map', async () => {
  await show()
  await expect.element(pin(JALOPY)).toBeVisible()
  const drag = (type: string, target: Element) => {
    const dataTransfer = new DataTransfer()
    dataTransfer.items.add(new File(['abc'], 'jam.m4a', { type: 'audio/mp4' }))
    const event = new DragEvent(type, { bubbles: true, cancelable: true, dataTransfer })
    act(() => void target.dispatchEvent(event))
    return event
  }
  const message = page.getByText(DROP_TO_IMPORT)
  const onMap = pin(JALOPY).element()
  const recordings = await db.recordings.count()
  drag('dragenter', onMap)
  expect(drag('dragover', onMap).defaultPrevented).toBe(true)
  expect(message.query()).toBeNull()
  expect(drag('drop', onMap).defaultPrevented).toBe(true)
  drag('dragenter', listRow('Kitchen').element())
  await expect.element(message).toBeVisible()
  drag('drop', listRow('Kitchen').element())
  await expect.element(listRow('jam')).toBeVisible()
  expect(await db.recordings.count()).toBe(recordings + 1)
})

it('closes a tune by a press on the middle of Close after a visit to another screen', async () => {
  const { router, address } = await show()
  await expect.element(pin(JALOPY)).toBeVisible()
  await act(() => router.navigate(destination('catalog').root))
  await expect.element(mapMain()).not.toBeInTheDocument()
  await act(() => router.navigate(MAP_ADDRESS))
  await openPlace(JALOPY)
  await panel(JALOPY)
    .getByRole('button', { name: openTuneName(TUNE_TITLE) })
    .click()
  await expect.element(close(TUNE)).toBeVisible()
  // React can leave the page's transition name in place, which stacks the page as one layer. It
  // does so only at times, so this stacks it the same way every time.
  const shownPage = [...tuneMain().element().children].find((child) =>
    child.contains(close(TUNE).element()),
  ) as HTMLElement
  shownPage.style.isolation = 'isolate'
  await close(TUNE).click()
  await expect.poll(address).toBe(MAP_ADDRESS)
})

it('gives focus back to the row when a recording closes by the keyboard', async () => {
  await show()
  await openPlace(JALOPY)
  const row = rowIn(JALOPY, 'Second set')
  act(() => (row.element() as HTMLElement).focus())
  await userEvent.keyboard('{Enter}')
  await expect.element(close(RECORDING)).toBeVisible()
  act(() => (close(RECORDING).element() as HTMLElement).focus())
  await userEvent.keyboard('{Enter}')
  await expect.element(mapMain()).toBeVisible()
  await expect.element(row).toHaveFocus()
})

it('keeps a place open under a page, and closes it from there onto the title', async () => {
  await show()
  await openPlace(JALOPY)
  await rowIn(JALOPY, 'Second set').click()
  await expect.element(close(RECORDING)).toBeVisible()
  await panel(JALOPY).getByRole('button', { name: CLOSE }).click()
  await expect.element(listRow('Kitchen')).toBeVisible()
  await expect.element(listColumn().getByRole('heading', { level: 1 })).toHaveFocus()
  await expect.element(recordingMain()).toBeVisible()
})

it('starts no map while List is chosen, at any width', async () => {
  const { load } = await show(RECORDINGS.root)
  await expect.element(listRow('Kitchen')).toBeVisible()
  await expect.element(tuneMain()).toBeVisible()
  await page.viewport(PHONE.width, PHONE.height)
  await expect.element(page.getByRole('main', { name: RECORDINGS.label })).toBeVisible()
  await page.viewport(WIDE.width, WIDE.height)
  await expect.element(tuneMain()).toBeVisible()
  expect(load).not.toHaveBeenCalled()
})

it('selects in the list beside the map, until a place takes the place of the list', async () => {
  await show()
  await listRow('Kitchen').click({ button: 'right' })
  await page.getByRole('menuitem', { name: SELECT }).click()
  await expect.element(listRow('Kitchen')).toHaveAttribute('aria-selected', 'true')
  await expect.element(views()).not.toBeInTheDocument()
  await openPlace(JALOPY)
  await expect.element(views()).toBeVisible()
  expect(listColumn().getByRole('button', { name: MORE_ACTIONS, exact: true }).query()).toBeNull()
  await panel(JALOPY).getByRole('button', { name: CLOSE }).click()
  await expect.element(listRow('Kitchen')).not.toHaveAttribute('aria-selected', 'true')
  await expect
    .element(listColumn().getByRole('button', { name: MORE_ACTIONS, exact: true }))
    .toBeVisible()
})

it('leads from the map to the recordings without a location', async () => {
  const { address } = await show()
  await mapMain()
    .getByRole('button', { name: withoutLocationLabel(2) })
    .click()
  await expect.poll(address).toBe(RECORDINGS.root)
  await expect.poll(() => rowNames(listColumn())).toHaveLength(2)
  await expect.element(listColumn().getByRole('heading', { level: 1 })).toHaveFocus()
})

it('says why the map is empty in its own column', async () => {
  await show()
  await expect.element(pin(CLIFFTOP)).toBeVisible()
  const search = page.getByRole('searchbox', { name: SEARCH_RECORDINGS })
  await search.fill('nothing like this')
  await expect.element(mapMain().getByRole('heading', { name: NOTHING_MATCHES })).toBeVisible()
  await expect.element(listColumn().getByRole('heading', { name: NOTHING_MATCHES })).toBeVisible()
  await db.recordings.bulkDelete(['r1', 'r2', 'r3', 'r4'])
  await search.clear()
  await expect.element(mapMain().getByRole('heading', { name: NO_LOCATIONS_TITLE })).toBeVisible()
  await expect.element(listRow('Kitchen')).toBeVisible()
})
