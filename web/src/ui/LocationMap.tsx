import { useCallback, useEffect, useRef, useState, type RefObject } from 'react'
import { isPrecise } from '../domain/placeDistances'
import {
  reportMapDrawError,
  type MapKit,
  type MapKitMap,
  type MapKitMapOptions,
} from '../platform/mapkit'
import { useMapKitState } from '../platform/useMapKit'
import { useOnline } from '../sync/SyncProvider'
import { PALETTE, type Scheme } from '../theme/tokens'
import { useScheme } from '../theme/useScheme'
import { mapOptions, MINIMUM_SPAN_M, regionAround } from './mapRegion'
import { useLatest } from './useLatest'
import { useResetOnChange } from './useResetOnChange'

/** Centers `map` on the spot and marks it, returning a call that takes the mark away. */
function markSpot(
  mapkit: MapKit,
  map: MapKitMap,
  lat: number,
  lon: number,
  accuracyM: number | null,
  scheme: Scheme,
): () => void {
  const center = new mapkit.Coordinate(lat, lon)
  map.region = regionAround(mapkit, lat, lon, Math.max(MINIMUM_SPAN_M, (accuracyM ?? 0) * 3))
  if (isPrecise(accuracyM)) {
    const pin = map.addAnnotation(new mapkit.MarkerAnnotation(center))
    return () => map.removeAnnotation(pin)
  }
  if (accuracyM === null) return () => {}
  const color = PALETTE[scheme].brand
  const circle = map.addOverlay(
    new mapkit.CircleOverlay(center, accuracyM, {
      style: new mapkit.Style({
        fillColor: color,
        fillOpacity: 0.2,
        strokeColor: color,
        lineWidth: 1,
      }),
    }),
  )
  return () => map.removeOverlay(circle)
}

export const MAP_UNAVAILABLE = 'The map is unavailable right now.'
export const MAP_NEEDS_CONNECTION = 'The map needs a connection.'

/**
 * What a map's space says when there is no map: it needs a connection offline, and is
 * unavailable when MapKit cannot load or draw. Null while MapKit loads, or when the map shows.
 */
// eslint-disable-next-line react-refresh/only-export-components
export function useMapMessage(
  status: 'loading' | 'ready' | 'unavailable',
  failed = false,
): string | null {
  const online = useOnline()
  if (!online) return MAP_NEEDS_CONNECTION
  return status === 'unavailable' || (status === 'ready' && failed) ? MAP_UNAVAILABLE : null
}

/** A map's parts: what draws it, where, and whether it shows. */
export interface DrawnMap {
  mapkit: MapKit | null
  scheme: Scheme
  /** The element the map draws into. */
  element: RefObject<HTMLDivElement | null>
  /** The map once drawn, else null. */
  map: RefObject<MapKitMap | null>
  /**
   * Whether the map is drawn. An effect that draws on it depends on this, since a map that comes
   * back, such as after a time offline, is a new one.
   */
  isShown: boolean
  /** Marks the map failed, from an effect that drew on it and threw. */
  fail(): void
  /** What the map's space says in place of the map, or null while it shows. */
  message: string | null
}

/**
 * A MapKit map: one map per scheme, made in `element` and torn down when it unmounts or a message
 * takes its place. A throw from MapKit marks it failed and shows the unavailable message.
 * `subject` names what the map shows; a new one clears a failure, so the map tries again.
 * `options` add to `mapOptions` and must not change between renders.
 */
// eslint-disable-next-line react-refresh/only-export-components
export function useMapKitMap(subject: string, options: MapKitMapOptions): DrawnMap {
  const { mapkit, status } = useMapKitState()
  const scheme = useScheme()
  const element = useRef<HTMLDivElement>(null)
  const map = useRef<MapKitMap | null>(null)
  const [failedFor, setFailedFor] = useState<string | null>(null)
  useResetOnChange(subject, () => setFailedFor(null))
  const message = useMapMessage(status, failedFor === subject)
  const isShown = mapkit !== null && message === null
  const subjectRef = useLatest(subject)
  const fail = useCallback(() => {
    const failedSubject = subjectRef.current
    // Deferred so the effect makes no synchronous state write.
    queueMicrotask(() => setFailedFor(failedSubject))
  }, [subjectRef])

  useEffect(() => {
    if (!mapkit || !element.current || !isShown) return
    let made: MapKitMap
    try {
      made = new mapkit.Map(element.current, { ...mapOptions(scheme), ...options })
    } catch (error) {
      reportMapDrawError('making a map', error)
      fail()
      return
    }
    map.current = made
    return () => {
      map.current = null
      try {
        made.destroy()
      } catch {
        // A map that cannot be torn down has nothing left to lose.
      }
    }
  }, [mapkit, scheme, isShown, options, fail])

  return { mapkit, scheme, element, map, isShown, fail, message }
}

const STILL: MapKitMapOptions = {
  isScrollEnabled: false,
  isZoomEnabled: false,
  showsZoomControl: false,
}

/** A `useMapKitMap` with no scroll, zoom, or zoom control. */
// eslint-disable-next-line react-refresh/only-export-components
export const useStillMap = (subject: string): DrawnMap => useMapKitMap(subject, STILL)

/** The message in the muted style of an empty state, filling the map's own space. */
export function MapMessage({ message, height }: { message: string; height: string | number }) {
  return (
    <div
      role="status"
      className="t-secondary text-secondary flex w-full items-center justify-center rounded-lg px-6 text-center"
      style={{ height }}
    >
      {message}
    </div>
  )
}

/**
 * A small still map of a spot: a pin for a precise point, or a circle as wide as the fix's
 * accuracy for a loose one. Draws nothing while MapKit JS loads, and says why when
 * it cannot load or draw. Apple's terms want an Apple map wherever an Apple address or venue
 * shows, so a page with a point shows one when it can.
 */
export function LocationMap({
  lat,
  lon,
  accuracyM,
  height = 180,
}: {
  lat: number
  lon: number
  accuracyM: number | null
  /** In CSS pixels. */
  height?: number
}) {
  // A new spot or scheme tries a failed map again.
  const { mapkit, scheme, element, map, isShown, fail, message } = useStillMap(
    `${lat},${lon},${accuracyM},${useScheme()}`,
  )

  useEffect(() => {
    const shown = map.current
    if (!mapkit || !shown) return
    try {
      const unmark = markSpot(mapkit, shown, lat, lon, accuracyM, scheme)
      return () => {
        try {
          unmark()
        } catch {
          // A map that cannot be cleared has nothing left to lose.
        }
      }
    } catch (error) {
      reportMapDrawError('marking a spot on a map', error)
      fail()
    }
  }, [mapkit, scheme, isShown, lat, lon, accuracyM, map, fail])

  if (message) return <MapMessage message={message} height={height} />
  if (!isShown) return null
  return (
    <div
      ref={element}
      aria-hidden
      className="ph-no-capture w-full overflow-hidden rounded-lg"
      style={{ height }}
    />
  )
}
