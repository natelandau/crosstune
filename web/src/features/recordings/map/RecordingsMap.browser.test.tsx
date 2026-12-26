import * as Sentry from '@sentry/react'
import { act } from '@testing-library/react'
import { page, userEvent } from 'vitest/browser'
import { beforeEach, expect, it, onTestFinished, vi } from 'vitest'
import type { PlaceOfRecordings } from '../../../domain/recordingPlaces'
import { MapKitContext } from '../../../platform/useMapKit'
import { fakeMapKit, type FakeMapKitOptions } from '../../../test/fakeMapKit'
import { fakeGeolocationForTest } from '../../../test/fakeGeolocation'
import { fakeLocationPermissionForTest } from '../../../test/fakeLocationPermission'
import { emulateReducedMotion } from '../../../test/reducedMotion'
import { renderWithProviders } from '../../../test/render'
import { MAP_NEEDS_CONNECTION, MAP_UNAVAILABLE } from '../../../ui/LocationMap'
import { CONTINUE } from '../../../ui/confirmCopy'
import { clearMapRegion, heldDevicePoint } from '../../../ui/mapRegionSession'
import { NO_CURRENT_LOCATION } from '../../recording/location/locationEditorCopy'
import { UNNAMED_PLACE } from '../../stats/copy'
import {
  MAP_LOCATION_ACCESS_OFF,
  MAP_LOCATION_NOTE_TITLE,
  SHOW_MY_LOCATION,
  withoutLocationLabel,
  YOUR_LOCATION,
  ZOOM_IN,
  ZOOM_OUT,
} from '../recordingsCopy'
import { LazyRecordingsMap } from './LazyRecordingsMap'
import type { RecordingsMapProps } from './RecordingsMap'

vi.mock('@sentry/react', { spy: true })

beforeEach(() => {
  clearMapRegion()
  vi.mocked(Sentry.captureException).mockClear()
})

function place(
  key: string,
  name: string | null,
  lat: number,
  lon: number,
  recordings: number,
): PlaceOfRecordings {
  return {
    key,
    name,
    address: null,
    lat,
    lon,
    isApproximate: false,
    recordingIds: Array.from({ length: recordings }, (_, i) => `${key}-${i}`),
  }
}

const JALOPY = place('jalopy', 'Jalopy Theatre', 40.6795, -74.0036, 23)
const SUNNYS = place('sunnys', "Sunny's Bar", 40.6756, -74.0169, 31)
const CLIFFTOP = place('clifftop', 'Clifftop', 38, -80.95, 120)
const UNNAMED = place('unnamed', null, 42.44, -76.5, 1)
const DUBLIN = place('dublin', 'Dublin', 53.35, -6.26, 1)

function setup(props: Partial<RecordingsMapProps> = {}, options: FakeMapKitOptions = {}) {
  const fake = fakeMapKit(options)
  const load = async () => fake.mapkit
  const onOpen = vi.fn()
  const map = (next: Partial<RecordingsMapProps>) => (
    <MapKitContext.Provider value={load}>
      <div style={{ width: 600, height: 500 }}>
        <LazyRecordingsMap
          places={[JALOPY, SUNNYS, CLIFFTOP]}
          narrowing=""
          openKey={null}
          onOpen={onOpen}
          withoutLocation={0}
          toolbar={null}
          onShowWithoutLocation={() => {}}
          controls="pointer"
          inset={0}
          {...props}
          {...next}
        />
      </div>
    </MapKitContext.Provider>
  )
  const view = renderWithProviders(map({}))
  const show = (next: Partial<RecordingsMapProps>) => view.rerender(map(next))
  const region = () => fake.seen.maps.at(-1)!.region
  return { ...view, ...fake, onOpen, show, region }
}

const pinNamed = (name: string) => page.getByRole('button', { name, exact: true })
const JALOPY_PIN = 'Jalopy Theatre, 23 recordings'
const CLIFFTOP_PIN = 'Clifftop, 120 recordings'
const BROOKLYN_GROUP = '2 places, 54 recordings'

const pinNames = () =>
  page
    .getByRole('button', { name: /recordings?$/ })
    .elements()
    .map((pin) => pin.getAttribute('aria-label'))

it('names each pin by its place and count, largest count first', async () => {
  setup({ places: [UNNAMED, JALOPY, CLIFFTOP] })
  await expect.poll(pinNames).toEqual([CLIFFTOP_PIN, JALOPY_PIN, `${UNNAMED_PLACE}, 1 recording`])
})

it('opens the place whose pin is pressed, and nothing for a press on the empty map', async () => {
  const { onOpen, tapMap } = setup()
  await pinNamed(CLIFFTOP_PIN).click()
  expect(onOpen).toHaveBeenLastCalledWith('clifftop')
  tapMap()
  expect(onOpen).toHaveBeenLastCalledWith(null)
})

it('zooms to the places of a pressed group and opens none', async () => {
  const { onOpen, region } = setup()
  await pinNamed(BROOKLYN_GROUP).click()
  await expect.element(pinNamed(JALOPY_PIN)).toBeInTheDocument()
  expect(region().span.longitudeDelta).toBeLessThan(0.1)
  expect(onOpen).not.toHaveBeenCalled()
})

it('splits two places at one point into pins that each open their own', async () => {
  const twin = { ...JALOPY, key: 'twin', name: 'Twin', recordingIds: ['t'] }
  const { onOpen } = setup({ places: [JALOPY, twin] })
  await pinNamed('2 places, 24 recordings').click()
  await pinNamed('Twin, 1 recording').click()
  expect(onOpen).toHaveBeenLastCalledWith('twin')
  await pinNamed(JALOPY_PIN).click()
  expect(onOpen).toHaveBeenLastCalledWith('jalopy')
})

it('keeps every pin through a drag, and draws them again at a new level', async () => {
  const { seen, moveMap, zoomMap } = setup()
  await expect.element(pinNamed(BROOKLYN_GROUP)).toBeInTheDocument()
  const before = [...seen.annotations]
  moveMap(39.5, -77)
  expect(seen.annotations).toEqual(before)
  expect(seen.annotations.every((pin, i) => pin === before[i])).toBe(true)
  zoomMap(512)
  await expect.element(pinNamed(JALOPY_PIN)).toBeInTheDocument()
})

it('moves only for a filter change, and only when no pin stays in view', async () => {
  // So a move the map must not make would land before the region is read.
  await emulateReducedMotion()
  const { show, region } = setup()
  await expect.element(pinNamed(CLIFFTOP_PIN)).toBeInTheDocument()
  const first = region()
  show({ places: [CLIFFTOP], narrowing: 'clifftop' })
  await expect.poll(pinNames).toEqual([CLIFFTOP_PIN])
  expect(region()).toEqual(first)
  // As a sync does, which brings other recordings to the same filters.
  show({ places: [DUBLIN], narrowing: 'clifftop' })
  expect(region()).toEqual(first)
  show({ places: [DUBLIN], narrowing: 'dublin' })
  await expect.poll(() => region().center.longitude).toBeCloseTo(DUBLIN.lon, 3)
})

it('comes back to the region it was left at', async () => {
  const first = setup()
  await expect.element(pinNamed(CLIFFTOP_PIN)).toBeInTheDocument()
  first.moveMap(39.1, -78.2)
  first.unmount()
  const { region } = setup()
  await expect.element(pinNamed(CLIFFTOP_PIN)).toBeInTheDocument()
  expect(region().center.latitude).toBeCloseTo(39.1, 6)
  expect(region().center.longitude).toBeCloseTo(-78.2, 6)
})

it('shows the open pin as pressed, and brings it out from under a panel', async () => {
  const { show, region } = setup({ places: [CLIFFTOP] })
  await expect.element(pinNamed(CLIFFTOP_PIN)).toHaveAttribute('aria-pressed', 'false')
  const before = region().center.latitude
  show({ places: [CLIFFTOP], openKey: 'clifftop', inset: 400 })
  await expect.element(pinNamed(CLIFFTOP_PIN)).toHaveAttribute('aria-pressed', 'true')
  await expect.poll(() => region().center.latitude).toBeLessThan(before)
})

it('shows a group as pressed only while it holds the open place', async () => {
  const { show } = setup()
  await expect.element(pinNamed(BROOKLYN_GROUP)).not.toHaveAttribute('aria-pressed')
  show({ openKey: 'jalopy' })
  await expect.element(pinNamed(BROOKLYN_GROUP)).toHaveAttribute('aria-pressed', 'true')
  await expect.element(pinNamed(CLIFFTOP_PIN)).toHaveAttribute('aria-pressed', 'false')
})

it('counts every press of a zoom button, also while the map still moves', async () => {
  const { region } = setup({ places: [CLIFFTOP] })
  await expect.element(pinNamed(CLIFFTOP_PIN)).toBeInTheDocument()
  const before = region().span.longitudeDelta
  const zoomIn = page.getByRole('button', { name: ZOOM_IN }).element() as HTMLElement
  zoomIn.click()
  zoomIn.click()
  await expect.poll(() => before / region().span.longitudeDelta).toBeCloseTo(4, 5)
  await page.getByRole('button', { name: ZOOM_OUT }).click()
  await expect.poll(() => before / region().span.longitudeDelta).toBeCloseTo(2, 5)
})

it('moves at once under reduced motion', async () => {
  await emulateReducedMotion()
  const { region } = setup({ places: [CLIFFTOP] })
  await expect.element(pinNamed(CLIFFTOP_PIN)).toBeInTheDocument()
  const before = region().span.longitudeDelta
  ;(page.getByRole('button', { name: ZOOM_IN }).element() as HTMLElement).click()
  expect(before / region().span.longitudeDelta).toBeCloseTo(2, 5)
})

/** Presses a button at once, so two presses can land inside one move of the map. */
const press = (name: string) =>
  (page.getByRole('button', { name, exact: true }).element() as HTMLElement).click()

it.each([
  ['a zoom button', () => press(ZOOM_IN)],
  ['a press on a group', () => press(BROOKLYN_GROUP)],
  ['a pinch', ({ zoomMap }: ReturnType<typeof setup>) => zoomMap(2)],
  ['a drag', ({ moveMap }: ReturnType<typeof setup>) => moveMap(45, -60)],
])('comes back to where %s left it, with the open place out of view', async (_name, move) => {
  await emulateReducedMotion()
  const first = setup({ openKey: 'clifftop' })
  await expect.element(pinNamed(CLIFFTOP_PIN)).toHaveAttribute('aria-pressed', 'true')
  const opened = first.region()
  move(first)
  const left = first.region()
  expect(left).not.toEqual(opened)
  first.unmount()

  const { region, show } = setup({ openKey: 'clifftop' })
  await expect.element(pinNamed(CLIFFTOP_PIN)).toHaveAttribute('aria-pressed', 'true')
  const isSameView = () => {
    expect(region().center.latitude).toBeCloseTo(left.center.latitude, 6)
    expect(region().center.longitude).toBeCloseTo(left.center.longitude, 6)
    expect(region().span.longitudeDelta).toBeCloseTo(left.span.longitudeDelta, 6)
  }
  isSameView()
  show({ openKey: 'clifftop', inset: 200 })
  isSameView()
  // Another place that opens does move the map.
  show({ openKey: 'jalopy', inset: 200 })
  show({ openKey: 'clifftop', inset: 200 })
  expect(region().center.longitude).not.toBeCloseTo(left.center.longitude, 6)
})

it('moves for a filter change that puts every pin out of view, with a place still in it', async () => {
  await emulateReducedMotion()
  const { show, region } = setup({ places: [CLIFFTOP] })
  await expect.element(pinNamed(CLIFFTOP_PIN)).toBeInTheDocument()
  const { center, span } = region()
  const point = span.longitudeDelta / 600
  const east = center.longitude + span.longitudeDelta / 2
  // The two share a pin, which goes where the larger one is.
  const outside = place('outside', 'Outside', center.latitude, east + 15 * point, 9)
  const inside = place('inside', 'Inside', center.latitude, east - 5 * point, 1)
  show({ places: [outside, inside], narrowing: 'side' })
  await expect.poll(() => region().center.longitude).toBeGreaterThan(center.longitude)
})

it('keeps focus on the place through a new level, without moving the map to it', async () => {
  await emulateReducedMotion()
  const { moveMap, zoomMap, region } = setup({ controls: 'touch' })
  await expect.element(pinNamed(CLIFFTOP_PIN)).toBeInTheDocument()
  // The position button comes before the pins.
  await userEvent.tab()
  await userEvent.tab()
  await expect.element(pinNamed(CLIFFTOP_PIN)).toHaveFocus()
  moveMap(45, -60)
  zoomMap(2)
  await expect.element(pinNamed(CLIFFTOP_PIN)).toHaveFocus()
  expect(region().center).toEqual({ latitude: 45, longitude: -60 })
})

it('keeps the region when the color scheme changes', async () => {
  const { seen, moveMap, region } = setup()
  await expect.element(pinNamed(CLIFFTOP_PIN)).toBeInTheDocument()
  moveMap(39.1, -78.2)
  const before = region()
  act(() => {
    document.documentElement.dataset.scheme = 'dark'
  })
  await expect.poll(() => seen.maps.length).toBe(2)
  await expect.element(pinNamed(CLIFFTOP_PIN)).toBeInTheDocument()
  expect(region().center.latitude).toBeCloseTo(before.center.latitude, 6)
  expect(region().center.longitude).toBeCloseTo(before.center.longitude, 6)
  expect(region().span.longitudeDelta).toBeCloseTo(before.span.longitudeDelta, 6)
})

it('leaves no listener and no pin behind', async () => {
  const { seen, mapListenerCount, unmount } = setup()
  await expect.element(pinNamed(CLIFFTOP_PIN)).toBeInTheDocument()
  expect(mapListenerCount()).toBeGreaterThan(0)
  unmount()
  expect(mapListenerCount()).toBe(0)
  expect(seen.annotations).toEqual([])
})

it.each([
  ['a press on a group', () => {}, () => press(BROOKLYN_GROUP)],
  ['a zoom button', () => {}, () => press(ZOOM_IN)],
  // The second press waits for the first one's move to end.
  ['a zoom that waits', () => (press(ZOOM_IN), press(ZOOM_IN)), () => {}],
])('says that the map is unavailable when MapKit fails on %s', async (_name, before, after) => {
  const options: FakeMapKitOptions = {}
  setup({}, options)
  await expect.element(pinNamed(BROOKLYN_GROUP)).toBeInTheDocument()
  before()
  options.moveFails = true
  after()
  await expect.element(page.getByText(MAP_UNAVAILABLE)).toBeVisible()
  expect(Sentry.captureException).toHaveBeenCalledOnce()
})

it('writes a large count the same way in every label', async () => {
  const large = { ...SUNNYS, recordingIds: Array.from({ length: 1200 }, (_, i) => `s${i}`) }
  setup({ places: [large, JALOPY, CLIFFTOP], withoutLocation: 1500 })
  await expect.element(pinNamed('2 places, 1,223 recordings')).toBeInTheDocument()
  await expect.element(page.getByRole('button', { name: /^1,500 / })).toBeVisible()
})

it('leads to the recordings without a location only when there are some', async () => {
  const onShowWithoutLocation = vi.fn()
  const { show } = setup({ withoutLocation: 12, onShowWithoutLocation })
  await page.getByRole('button', { name: withoutLocationLabel(12) }).click()
  expect(onShowWithoutLocation).toHaveBeenCalledOnce()
  show({ withoutLocation: 0 })
  expect(page.getByRole('button', { name: withoutLocationLabel(0) }).query()).toBeNull()
})

it('shows the pins once Apple accepts a token it had refused', async () => {
  const { dispatch } = setup()
  await expect.element(pinNamed(CLIFFTOP_PIN)).toBeInTheDocument()
  act(() => dispatch('error', { status: 'Too Many Requests' }))
  await expect.element(page.getByText(MAP_UNAVAILABLE)).toBeVisible()
  act(() => dispatch('configuration-change', { status: 'Refreshed' }))
  await expect.element(pinNamed(CLIFFTOP_PIN)).toBeInTheDocument()
})

it('says that the map needs a connection while offline, then shows the pins', async () => {
  const onLine = vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
  setup()
  await expect.element(page.getByText(MAP_NEEDS_CONNECTION)).toBeVisible()
  onLine.mockReturnValue(true)
  act(() => void window.dispatchEvent(new Event('online')))
  await expect.element(pinNamed(CLIFFTOP_PIN)).toBeInTheDocument()
})

it.each([
  ['be made', { mapFails: true }],
  ['show its first view', { moveFails: true }],
  ['take a pin', { decorationFails: true }],
])('says that the map is unavailable, and reports it once, when it cannot %s', async (_, fails) => {
  setup({}, fails)
  await expect.element(page.getByText(MAP_UNAVAILABLE)).toBeVisible()
  expect(Sentry.captureException).toHaveBeenCalledOnce()
})

const positionButton = () => page.getByRole('button', { name: SHOW_MY_LOCATION })
const note = () => page.getByRole('region', { name: MAP_LOCATION_NOTE_TITLE })
const mark = () => page.getByRole('img', { name: YOUR_LOCATION })

it.each(['prompt', 'unknown'] as const)(
  'explains before it asks for the position while the permission is %s, and asks once',
  async (state) => {
    await emulateReducedMotion()
    fakeLocationPermissionForTest(state)
    const geolocation = fakeGeolocationForTest()
    const { region } = setup()
    await positionButton().click()
    await expect.element(note()).toBeVisible()
    expect(geolocation.requests()).toBe(0)
    const go = note().getByRole('button', { name: CONTINUE })
    await go.click()
    await expect.element(go).toBeDisabled()
    await positionButton().click()
    expect(geolocation.requests()).toBe(1)
    act(() => geolocation.find(DUBLIN.lat, DUBLIN.lon))
    await expect.element(mark()).toBeVisible()
    await expect.element(note()).not.toBeInTheDocument()
    await expect.element(positionButton()).toHaveFocus()
    expect(region().center.latitude).toBeCloseTo(DUBLIN.lat, 1)
    expect(region().center.longitude).toBeCloseTo(DUBLIN.lon, 1)
  },
)

it('moves the map to the position with no note where access is on', async () => {
  await emulateReducedMotion()
  fakeLocationPermissionForTest('granted')
  const geolocation = fakeGeolocationForTest()
  const { region } = setup()
  await positionButton().click()
  expect(note().query()).toBeNull()
  act(() => geolocation.find(DUBLIN.lat, DUBLIN.lon))
  await expect.element(mark()).toBeVisible()
  expect(region().center.latitude).toBeCloseTo(DUBLIN.lat, 1)
})

it('says that access is off, and asks nothing, where the browser denies it', async () => {
  fakeLocationPermissionForTest('denied')
  const geolocation = fakeGeolocationForTest()
  setup()
  await positionButton().click()
  await expect.element(page.getByText(MAP_LOCATION_ACCESS_OFF)).toBeVisible()
  expect(note().query()).toBeNull()
  expect(geolocation.requests()).toBe(0)
})

it('takes the message away once the musician turns access on', async () => {
  const permission = fakeLocationPermissionForTest('denied')
  setup()
  await positionButton().click()
  await expect.element(page.getByRole('alert')).toBeVisible()
  act(() => permission.set('granted'))
  await expect.element(page.getByRole('alert')).not.toBeInTheDocument()
})

it.each([
  ['asks', 'granted', 1],
  ['says that access is off', 'denied', 0],
] as const)(
  '%s with no note when it is pressed before the browser says that access is %s',
  async (_, state, requests) => {
    let answer = () => {}
    const answersAfter = new Promise<void>((resolve) => {
      answer = resolve
    })
    fakeLocationPermissionForTest(state, { answersAfter })
    const geolocation = fakeGeolocationForTest()
    setup()
    await positionButton().click()
    expect(note().query()).toBeNull()
    expect(geolocation.requests()).toBe(0)
    await act(async () => answer())
    await expect.poll(geolocation.requests).toBe(requests)
    await expect
      .poll(() => page.getByText(MAP_LOCATION_ACCESS_OFF).elements())
      .toHaveLength(1 - requests)
    expect(note().query()).toBeNull()
  },
)

it('says that access is off once the musician denies the question', async () => {
  const permission = fakeLocationPermissionForTest('prompt')
  const geolocation = fakeGeolocationForTest()
  setup()
  await positionButton().click()
  await note().getByRole('button', { name: CONTINUE }).click()
  act(() => {
    permission.set('denied')
    geolocation.fail()
  })
  await expect.element(page.getByText(MAP_LOCATION_ACCESS_OFF)).toBeVisible()
  await expect.element(note()).not.toBeInTheDocument()
})

it('says that it found no position though access is on, and can try again', async () => {
  fakeLocationPermissionForTest('granted')
  const geolocation = fakeGeolocationForTest()
  setup()
  await positionButton().click()
  act(() => geolocation.fail())
  await expect.element(page.getByText(NO_CURRENT_LOCATION)).toBeVisible()
  await positionButton().click()
  act(() => geolocation.find(DUBLIN.lat, DUBLIN.lon))
  await expect.element(mark()).toBeVisible()
  await expect.element(page.getByText(NO_CURRENT_LOCATION)).not.toBeInTheDocument()
})

it.each([
  ['says that it found no position', 2, 1],
  ['says nothing once the question closes with no answer', 1, 0],
] as const)('%s while the browser would ask again', async (_, code, messages) => {
  fakeLocationPermissionForTest('prompt')
  const geolocation = fakeGeolocationForTest()
  setup()
  await positionButton().click()
  await note().getByRole('button', { name: CONTINUE }).click()
  act(() => geolocation.fail(code))
  await expect.element(note()).not.toBeInTheDocument()
  expect(page.getByText(NO_CURRENT_LOCATION).elements()).toHaveLength(messages)
})

it('drops a position that arrives after the map has gone', async () => {
  fakeLocationPermissionForTest('granted')
  const geolocation = fakeGeolocationForTest()
  const { unmount } = setup()
  await positionButton().click()
  unmount()
  geolocation.find(DUBLIN.lat, DUBLIN.lon)
  await Promise.resolve()
  expect(heldDevicePoint()).toBeNull()
})

it('takes the note away when the musician presses the map', async () => {
  fakeLocationPermissionForTest('prompt')
  setup()
  await positionButton().click()
  await expect.element(note()).toBeVisible()
  await pinNamed(CLIFFTOP_PIN).click()
  await expect.element(note()).not.toBeInTheDocument()
})

it('makes a move that waits once a map hidden in the meantime shows again', async () => {
  const { region, container } = setup({ places: [CLIFFTOP] })
  await expect.element(pinNamed(CLIFFTOP_PIN)).toBeInTheDocument()
  const before = region().span.longitudeDelta
  const box = container.querySelector<HTMLElement>('[style*="600px"]')!
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  onTestFinished(() => void vi.useRealTimers())
  press(ZOOM_IN)
  press(ZOOM_IN)
  await act(async () => {
    box.style.display = 'none'
    // The map learns its new size at the next frame.
    await new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)))
  })
  await act(() => vi.runAllTimersAsync())
  vi.useRealTimers()
  box.style.display = ''
  await expect.poll(() => before / region().span.longitudeDelta).toBeCloseTo(4, 5)
})

it('drops a move that waits when the musician drags the map', async () => {
  const { region, moveMap } = setup({ places: [CLIFFTOP] })
  await expect.element(pinNamed(CLIFFTOP_PIN)).toBeInTheDocument()
  const before = region().span.longitudeDelta
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  onTestFinished(() => void vi.useRealTimers())
  press(ZOOM_IN)
  press(ZOOM_IN)
  moveMap(38, -81, { settle: false })
  await act(() => vi.runAllTimersAsync())
  expect(before / region().span.longitudeDelta).toBeCloseTo(2, 5)
})
