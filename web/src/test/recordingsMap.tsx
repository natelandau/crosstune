import { page } from 'vitest/browser'
import { expect, vi } from 'vitest'
import type { CrosstuneDb } from '../db/schema'
import type { LocalRecording } from '../db/types'
import type { PlaybackEngine } from '../features/player/playbackEngine'
import type { Player } from '../features/player/usePlayer'
import { LIST_VIEW, MAP_VIEW, SHOW_RECORDINGS_AS } from '../features/recordings/recordingsCopy'
import { destination } from '../layout/destinations'
import type { Density } from '../platform/density'
import { MapKitContext } from '../platform/useMapKit'
import { AnalyticsProvider } from '../usage/AnalyticsProvider'
import { recordingAnalytics } from '../usage/testing'
import { fakeMapKit } from './fakeMapKit'
import { PHONE } from './practice'
import { renderApp } from './renderApp'
import { recordingRow } from './rows'

export const MAP_ADDRESS = `${destination('recordings').root}?view=map`
export const JALOPY = 'Jalopy Theatre'
export const CLIFFTOP = 'Clifftop'

/** Where a recording was made. */
export const at = (name: string, lat: number, lon: number): Partial<LocalRecording> => ({
  place_name: name,
  place_lat: lat,
  place_lon: lon,
})

/** Two places far apart, with a recording in A at each, and two recordings with no location. */
export async function seedPlaces(db: CrosstuneDb) {
  await db.recordings.bulkPut([
    recordingRow('r1', { label: 'Porch jam', key: 'A', ...at(JALOPY, 40.68, -74) }),
    recordingRow('r2', { label: 'Second set', key: 'G', ...at(JALOPY, 40.68, -74) }),
    recordingRow('r3', { label: 'Last call', key: 'A', ...at(JALOPY, 40.68, -74) }),
    recordingRow('r4', { label: 'Camp tune', key: 'A', ...at(CLIFFTOP, 38, -80.95) }),
    recordingRow('r5', { label: 'Kitchen', key: 'A' }),
    recordingRow('r6', { label: 'Car idea', key: 'G' }),
  ])
}

/** Renders the app on the recordings map, over a fake MapKit. */
export async function showRecordingsMap(
  db: CrosstuneDb,
  {
    path = MAP_ADDRESS,
    frame = PHONE,
    density = 'touch',
    player,
    playbackEngine,
    browserHistory,
  }: {
    path?: string
    frame?: typeof PHONE
    density?: Density
    player?: Player
    playbackEngine?: PlaybackEngine
    browserHistory?: boolean
  } = {},
) {
  const fake = fakeMapKit()
  const load = vi.fn(async () => fake.mapkit)
  const analytics = recordingAnalytics()
  const { router, unmount } = await renderApp({
    path,
    db,
    frame,
    density,
    player,
    playbackEngine,
    browserHistory,
    wrap: (app) => (
      <MapKitContext.Provider value={load}>
        <AnalyticsProvider client={analytics}>{app}</AnalyticsProvider>
      </MapKitContext.Provider>
    ),
  })
  const address = () => router.state.location.pathname + router.state.location.search
  return { ...fake, load, analytics, router, unmount, address }
}

export const pin = (place: string) => page.getByRole('button', { name: new RegExp(`^${place}, `) })
export const panel = (place: string) => page.getByRole('region', { name: place, exact: true })
export const heading = (place: string) =>
  panel(place).getByRole('heading', { name: place, exact: true })
export const views = () => page.getByRole('radiogroup', { name: SHOW_RECORDINGS_AS })
export const mapView = () => views().getByRole('radio', { name: MAP_VIEW })
export const listView = () => views().getByRole('radio', { name: LIST_VIEW })
export const rowIn = (place: string, name: string) =>
  panel(place).getByRole('row', { name: new RegExp(`^${name}`) })
export const rowNames = (scope: ReturnType<typeof panel>) =>
  scope
    .getByRole('row')
    .elements()
    .map((row) => row.getAttribute('aria-label') ?? row.textContent)

/** Opens a place as a finger or the mouse does. */
export async function openPlace(name: string) {
  await pin(name).click()
  await expect.element(heading(name)).toHaveFocus()
}
