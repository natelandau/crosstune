import * as Sentry from '@sentry/react'
import { act } from '@testing-library/react'
import type { ReactNode } from 'react'
import { page } from 'vitest/browser'
import { beforeEach, expect, it, vi } from 'vitest'
import { MapKitContext } from '../platform/useMapKit'
import { fakeMapKit, type FakeMapKitOptions } from '../test/fakeMapKit'
import { renderWithProviders } from '../test/render'
import { LocationMap, MAP_NEEDS_CONNECTION, MAP_UNAVAILABLE } from './LocationMap'

vi.mock('@sentry/react', { spy: true })

beforeEach(() => void vi.mocked(Sentry.captureException).mockClear())

function setup(
  point: { accuracyM: number | null },
  options: FakeMapKitOptions = {},
  scheme: 'light' | 'dark' = 'light',
) {
  const { mapkit, seen, dispatch } = fakeMapKit(options)
  const load = vi.fn(async () => mapkit)
  const wrap = (children: ReactNode) => (
    <MapKitContext.Provider value={load}>{children}</MapKitContext.Provider>
  )
  const view = renderWithProviders(wrap(<LocationMap lat={36.66} lon={-80.92} {...point} />), {
    scheme,
  })
  return { ...view, seen, load, wrap, dispatch }
}

it.each([
  { fix: 'a precise fix', accuracyM: 20 },
  { fix: 'a fix just precise enough for a pin', accuracyM: 50 },
  { fix: 'a fix with no accuracy, as a file location has', accuracyM: null },
])('pins $fix', async ({ accuracyM }) => {
  const { seen } = setup({ accuracyM })
  await expect.poll(() => seen.annotations.length).toBe(1)
  expect(seen.overlays).toEqual([])
})

it('shows a circle as wide as the accuracy for a loose fix', async () => {
  const { seen } = setup({ accuracyM: 80 })
  await expect.poll(() => seen.overlays.length).toBe(1)
  expect(seen.overlays[0]!.radius).toBe(80)
  expect(seen.overlays[0]).toMatchObject({ center: { latitude: 36.66, longitude: -80.92 } })
  expect(seen.annotations).toEqual([])
})

it('holds the map still and in the app scheme', async () => {
  const { seen } = setup({ accuracyM: 20 }, {}, 'dark')
  await expect.poll(() => seen.maps.length).toBe(1)
  expect(seen.maps[0]!.options).toMatchObject({
    isScrollEnabled: false,
    isZoomEnabled: false,
    isRotationEnabled: false,
    colorScheme: 'dark',
  })
})

it('fits the whole accuracy circle of a loose fix', async () => {
  const accuracyM = 500
  const { seen } = setup({ accuracyM })
  await expect.poll(() => seen.maps.length).toBe(1)
  const { span } = seen.maps[0]!.region as { span: { latitudeDelta: number } }
  const metersPerDegree = 111_320
  expect(span.latitudeDelta * metersPerDegree).toBeGreaterThanOrEqual(accuracyM * 2)
})

/** The map itself, which the message that takes its place is not. */
const drawn = (container: HTMLElement) => container.querySelector('[aria-hidden]')
const drawnMap = page.getByCss('body > div [aria-hidden]').first()

it('says nothing while MapKit loads, then that the map is unavailable when it cannot', async () => {
  let resolve: (value: null) => void = () => {}
  const load = vi.fn(() => new Promise<null>((r) => (resolve = r)))
  const { container } = renderWithProviders(
    <MapKitContext.Provider value={load}>
      <LocationMap lat={1} lon={2} accuracyM={10} />
    </MapKitContext.Provider>,
  )
  await expect.poll(() => load.mock.calls.length).toBe(1)
  expect(container).toBeEmptyDOMElement()
  await act(async () => resolve(null))
  await expect.element(page.getByText(MAP_UNAVAILABLE)).toBeVisible()
  expect(page.getByText(MAP_NEEDS_CONNECTION).query()).toBeNull()
})

it('says the map is unavailable when the map cannot be made', async () => {
  const { seen, load } = setup({ accuracyM: 20 }, { mapFails: true })
  await expect.poll(() => load.mock.calls.length).toBe(1)
  await expect.element(page.getByText(MAP_UNAVAILABLE)).toBeVisible()
  expect(seen.maps).toEqual([])
  expect(Sentry.captureException).toHaveBeenCalledOnce()
})

it('says the map needs a connection when the browser is offline', async () => {
  vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
  setup({ accuracyM: 20 })
  await expect.element(page.getByText(MAP_NEEDS_CONNECTION)).toBeVisible()
  expect(page.getByText(MAP_UNAVAILABLE).query()).toBeNull()
})

it('draws the map and its mark again once the browser is back online', async () => {
  const { container, seen } = setup({ accuracyM: 20 })
  await expect.poll(() => seen.annotations.length).toBe(1)
  const onLine = vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
  act(() => void window.dispatchEvent(new Event('offline')))
  await expect.element(page.getByText(MAP_NEEDS_CONNECTION)).toBeVisible()

  onLine.mockReturnValue(true)
  act(() => void window.dispatchEvent(new Event('online')))

  await expect.element(drawnMap).toBeInTheDocument()
  expect(seen.maps.at(-1)!.element).toBe(drawn(container))
  expect(seen.annotations).toHaveLength(1)
})

it('moves the same map and its mark to a new point', async () => {
  const { seen, rerender, wrap } = setup({ accuracyM: 20 })
  await expect.poll(() => seen.annotations.length).toBe(1)
  rerender(wrap(<LocationMap lat={40} lon={-70} accuracyM={80} />))
  await expect.poll(() => seen.overlays.length).toBe(1)
  expect(seen.annotations).toEqual([])
  expect(seen.maps).toHaveLength(1)
  expect(seen.maps[0]!.destroyed).toBe(false)
  expect(seen.maps[0]!.region?.center).toMatchObject({ latitude: 40, longitude: -70 })
})

it('lets the map go when it leaves', async () => {
  const { seen, unmount } = setup({ accuracyM: 20 })
  await expect.poll(() => seen.maps.length).toBe(1)
  unmount()
  expect(seen.maps[0]!.destroyed).toBe(true)
})

it('says the map is unavailable when MapKit reports Too Many Requests', async () => {
  const { seen, dispatch } = setup({ accuracyM: 20 })
  await expect.poll(() => seen.maps.length).toBe(1)
  expect(page.getByText(MAP_UNAVAILABLE).query()).toBeNull()

  act(() => dispatch('error', { status: 'Too Many Requests' }))

  await expect.element(page.getByText(MAP_UNAVAILABLE)).toBeVisible()
  expect(seen.maps[0]!.destroyed).toBe(true)
})

it('keeps the map through an error that leaves MapKit usable', async () => {
  const { container, seen, dispatch } = setup({ accuracyM: 20 })
  await expect.poll(() => seen.maps.length).toBe(1)
  act(() => dispatch('error', { status: 'Network Error' }))
  expect(drawn(container)).not.toBeNull()
  expect(seen.maps[0]!.destroyed).toBe(false)
})

it('draws the map again once MapKit configures itself after a throttle', async () => {
  const { container, seen, dispatch } = setup({ accuracyM: 20 })
  await expect.poll(() => seen.maps.length).toBe(1)
  act(() => dispatch('error', { status: 'Too Many Requests' }))
  await expect.element(drawnMap).not.toBeInTheDocument()

  act(() => dispatch('configuration-change', { status: 'Refreshed' }))

  await expect.poll(() => seen.maps.length).toBe(2)
  await expect.element(drawn(container) as HTMLElement).toBeInTheDocument()
})

it('keeps the map gone once MapKit refuses its token', async () => {
  const { seen, dispatch } = setup({ accuracyM: 20 })
  await expect.poll(() => seen.maps.length).toBe(1)
  act(() => dispatch('error', { status: 'Unauthorized' }))
  await expect.element(drawnMap).not.toBeInTheDocument()

  act(() => dispatch('configuration-change', { status: 'Refreshed' }))

  await expect.element(drawnMap).not.toBeInTheDocument()
  expect(seen.maps).toHaveLength(1)
})

it('lets a half-built map go when the pin cannot be added', async () => {
  const { seen, load } = setup({ accuracyM: 20 }, { decorationFails: true })
  await expect.poll(() => load.mock.calls.length).toBe(1)
  await expect.poll(() => seen.maps.length).toBe(1)
  await expect.element(drawnMap).not.toBeInTheDocument()
  expect(seen.maps[0]!.destroyed).toBe(true)
  expect(Sentry.captureException).toHaveBeenCalledOnce()
})

it('keeps the map out of session replay', async () => {
  const { container, seen } = setup({ accuracyM: 20 })
  await expect.poll(() => seen.maps.length).toBe(1)
  expect(drawn(container)).toHaveClass('ph-no-capture')
})
