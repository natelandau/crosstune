import { act } from '@testing-library/react'
import { page, userEvent } from 'vitest/browser'
import { beforeEach, expect, it } from 'vitest'
import { META_RECORDINGS_FILTERS, setMeta } from '../../../db/meta'
import type { CrosstuneDb } from '../../../db/schema'
import { destination } from '../../../layout/destinations'
import { openTestDb } from '../../../test/db'
import { PHONE } from '../../../test/practice'
import {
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
} from '../../../test/recordingsMap'
import { emulateReducedMotion } from '../../../test/reducedMotion'
import { recordingRow } from '../../../test/rows'
import { RECORDING } from '../../../text/format'
import { CLOSE } from '../../../ui/confirmCopy'
import { filtersLabel } from '../../../ui/filterCopy'
import { clearMapRegion } from '../../../ui/mapRegionSession'
import { clearOpenPlace } from '../../../ui/openPlaceSession'
import { SELECT } from '../../selection/selectionCopy'
import { EXPAND_PLACE_PANEL, SEARCH_RECORDINGS } from '../recordingsCopy'
import { DEFAULT_RECORDINGS_FILTERS } from '../recordingsFilters'

const RECORDINGS = destination('recordings')
const SIDEWAYS = { width: 844, height: 390 }

let db: CrosstuneDb

beforeEach(async () => {
  db = openTestDb()
  clearMapRegion()
  clearOpenPlace()
  await seedPlaces(db)
})

async function show(options: Parameters<typeof showRecordingsMap>[1] = {}) {
  await emulateReducedMotion()
  return showRecordingsMap(db, { frame: SIDEWAYS, ...options })
}

const listRow = (name: string) => page.getByRole('row', { name: new RegExp(`^${name}`) })
const handle = () => page.getByRole('button', { name: EXPAND_PLACE_PANEL })
const search = () => page.getByRole('searchbox', { name: SEARCH_RECORDINGS })
const listScroller = () =>
  page
    .getByRole('region', { name: RECORDINGS.label, exact: true })
    .element()
    .closest<HTMLElement>('[data-pane-scroller]')!

const addRecordings = (count: number) =>
  db.recordings.bulkPut(
    Array.from({ length: count }, (_, index) =>
      recordingRow(`more-${index}`, { label: `More ${index}` }),
    ),
  )

it('shows a place in place of the list, and brings the list back where it was', async () => {
  await addRecordings(30)
  await show()
  await expect.element(listRow('More 7')).toBeInTheDocument()
  const delivered = new Promise((resolve) =>
    listScroller().addEventListener('scroll', resolve, { once: true }),
  )
  listScroller().scrollTop = 600
  await delivered

  await openPlace(JALOPY)
  expect(rowNames(panel(JALOPY))).toHaveLength(3)
  await expect.element(heading(JALOPY)).toBeInViewport()
  await expect.element(listRow('More 7')).not.toBeInTheDocument()
  await expect.element(search()).not.toBeInTheDocument()

  await panel(JALOPY).getByRole('button', { name: CLOSE }).click()
  await expect.element(panel(JALOPY)).not.toBeInTheDocument()
  await expect.element(pin(JALOPY)).toHaveFocus()
  expect(listScroller().scrollTop).toBe(600)
})

it('keeps the place, the search, a set filter, and the map through a turn and back', async () => {
  await setMeta(db, META_RECORDINGS_FILTERS, {
    ...DEFAULT_RECORDINGS_FILTERS,
    key: { kind: 'is', value: 'A' },
  })
  const oneFilterSet = page.getByRole('button', { name: filtersLabel(1), exact: true })
  const { seen, moveMap, address } = await show({ frame: PHONE })
  await search().fill('porch')
  await openPlace(JALOPY)
  act(() => moveMap(40.7, -74))
  await page.viewport(SIDEWAYS.width, SIDEWAYS.height)
  await expect.element(handle()).not.toBeInTheDocument()
  await expect.element(rowIn(JALOPY, 'Porch jam')).toBeVisible()
  await expect.element(pin(JALOPY)).toHaveAttribute('aria-pressed', 'true')
  await expect.element(oneFilterSet).toBeVisible()
  await page.viewport(PHONE.width, PHONE.height)
  await expect.element(handle()).toBeVisible()
  await expect.element(pin(JALOPY)).toHaveAttribute('aria-pressed', 'true')
  await expect.element(rowIn(JALOPY, 'Porch jam')).toBeVisible()
  await expect.element(search()).toHaveValue('porch')
  await expect.element(oneFilterSet).toBeVisible()
  expect(address()).toBe(MAP_ADDRESS)
  expect(seen.maps).toHaveLength(1)
  expect(seen.maps[0]!.region.center.latitude).toBeCloseTo(40.7, 1)
})

it('keeps focus in the search field through a turn', async () => {
  await show({ frame: PHONE })
  await search().fill('porch')
  await page.viewport(SIDEWAYS.width, SIDEWAYS.height)
  await expect.element(listRow('Porch jam')).toBeVisible()
  await expect.element(search()).toHaveFocus()
})

it('shows the list alone, and starts no map, while List is chosen', async () => {
  const { load, seen } = await show({ path: RECORDINGS.root })
  await expect.element(listRow('Kitchen')).toBeVisible()
  expect(load).not.toHaveBeenCalled()
  await mapView().click()
  await expect.element(pin(JALOPY)).toBeVisible()
  await expect.element(mapView()).toHaveFocus()
  await listView().click()
  await expect.element(pin(JALOPY)).not.toBeInTheDocument()
  await expect.element(listRow('Kitchen')).toBeVisible()
  await expect.element(listView()).toHaveFocus()
  expect(seen.maps).toHaveLength(1)
})

it('opens a recording over the full screen, and returns to the place by Back', async () => {
  const { router, seen, address, moveMap } = await show()
  await openPlace(JALOPY)
  act(() => moveMap(39, -77))
  await rowIn(JALOPY, 'Porch jam').click()
  const recording = page.getByRole('main', { name: RECORDING, exact: true })
  await expect.element(recording).toBeVisible()
  await expect.element(heading(JALOPY)).not.toBeInTheDocument()
  await expect.element(pin(JALOPY)).not.toBeInTheDocument()
  await act(() => router.navigate(-1))
  await expect.poll(address).toBe(MAP_ADDRESS)
  await expect.element(rowIn(JALOPY, 'Porch jam')).toBeVisible()
  await expect.element(pin(JALOPY)).toBeVisible()
  expect(seen.maps.filter((map) => !map.destroyed)).toEqual([seen.maps[0]])
  expect(seen.maps[0]!.region.center.latitude).toBeCloseTo(39, 6)
})

it('selects in the list beside the map', async () => {
  await show()
  await listRow('Kitchen').click({ button: 'right' })
  await page.getByRole('menuitem', { name: SELECT }).click()
  await expect.element(listRow('Kitchen')).toHaveAttribute('aria-selected', 'true')
  await expect.element(pin(JALOPY)).toBeVisible()
  await userEvent.keyboard('{Escape}')
  await expect.element(listRow('Kitchen')).not.toHaveAttribute('aria-selected', 'true')
})
