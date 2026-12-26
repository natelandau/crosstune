import { clearMapRegion } from './mapRegionSession'
import { clearOpenPlace } from './openPlaceSession'
import { clearSearchQueries } from './searchSession'

/** Whoever signs in next in this tab must not inherit what the previous user searched or opened. */
export function clearSessionState(): void {
  clearSearchQueries()
  clearOpenPlace()
  clearMapRegion()
}
