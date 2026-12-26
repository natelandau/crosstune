import type { MapKit, MapKitMap } from '../../../platform/mapkit'
import { centeredAnchor } from '../../../ui/mapRegion'
import type { DevicePoint } from '../../../ui/mapRegionSession'
import { YOUR_LOCATION } from '../recordingsCopy'

const SIZE_PT = 16

// Smaller than any pin, with no number and a wide halo, so it never looks like a place.
const MARK =
  'bg-accent-fill border-on-accent-fill ring-tint-strongest pointer-events-none rounded-full border-2 ring-8'

/**
 * Marks the device's position on the map, and returns a call that takes the mark away. It is not
 * MapKit's own user location, which asks the browser for the position by itself.
 */
export function markPosition(mapkit: MapKit, map: MapKitMap, { lat, lon }: DevicePoint) {
  const mark = document.createElement('div')
  mark.className = MARK
  Object.assign(mark.style, { width: `${SIZE_PT}px`, height: `${SIZE_PT}px` })
  mark.setAttribute('role', 'img')
  mark.setAttribute('aria-label', YOUR_LOCATION)
  const annotation = map.addAnnotation(
    new mapkit.Annotation(new mapkit.Coordinate(lat, lon), () => mark, {
      anchorOffset: centeredAnchor(SIZE_PT),
      calloutEnabled: false,
    }),
  )
  return () => map.removeAnnotation(annotation)
}
