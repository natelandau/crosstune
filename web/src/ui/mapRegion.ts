import type { MapKit, MapKitMapOptions } from '../platform/mapkit'
import type { Scheme } from '../theme/tokens'

/** The least ground a map of a spot spans, so a pin shows the streets around it. */
export const MINIMUM_SPAN_M = 400
const M_PER_DEGREE_LATITUDE = 111_320

/** A region centered on a point, `spanM` meters tall. */
export function regionAround(mapkit: MapKit, lat: number, lon: number, spanM = MINIMUM_SPAN_M) {
  const latitudeDelta = spanM / M_PER_DEGREE_LATITUDE
  // A degree of longitude shrinks toward the poles.
  const longitudeDelta = latitudeDelta / Math.max(Math.cos((lat * Math.PI) / 180), 0.01)
  return new mapkit.CoordinateRegion(
    new mapkit.Coordinate(lat, lon),
    new mapkit.CoordinateSpan(latitudeDelta, longitudeDelta),
  )
}

/** The whole world, for a map with nowhere better to start. */
export const worldRegion = (mapkit: MapKit) =>
  new mapkit.CoordinateRegion(new mapkit.Coordinate(20, 0), new mapkit.CoordinateSpan(140, 360))

/**
 * The `anchorOffset` that centers an element `height` points tall on its point, or `offset` points
 * from it. MapKit puts the element's bottom middle on the point, then subtracts this.
 */
export const centeredAnchor = (height: number, offset = { x: 0, y: 0 }) =>
  new DOMPoint(-offset.x, -height / 2 - offset.y)

/** What every map in the app starts with: north up, no map type, compass, or scale, in `scheme`. */
export const mapOptions = (scheme: Scheme): MapKitMapOptions => ({
  isRotationEnabled: false,
  showsMapTypeControl: false,
  showsCompass: 'hidden',
  showsScale: 'hidden',
  colorScheme: scheme,
})
