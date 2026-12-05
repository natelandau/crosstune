import { MapPin } from 'lucide-react'
import { useEffect, useRef, useState } from 'react'
import type { MapKit, MapKitMap } from '../../../platform/mapkit'
import { useMapKitState } from '../../../platform/useMapKit'
import { useScheme } from '../../../theme/useScheme'
import { MapMessage, useMapMessage } from '../../../ui/LocationMap'
import { mapOptions } from '../../../ui/mapRegion'
import {
  countRecordings,
  PLACES_HEADER,
  PLACES_LINE,
  placesHeadline,
  rankedRowLabel,
  UNNAMED_PLACE,
} from '../copy'
import type { RecordingPlace } from '../types'
import { StatsCard } from './StatsCard'

const MAP_HEIGHT = 240
/** The pin sizes, in CSS pixels, of a place with the fewest and the most recordings. */
const PIN_MIN = 26
const PIN_MAX = 44
/** Room around the outer pins when the map fits them all. */
const FIT_PADDING = PIN_MAX
/** The least ground the map spans, in degrees, so a single place shows its surroundings. */
const MINIMUM_SPAN_DEGREES = 0.02

const placeName = (place: RecordingPlace) => place.name ?? UNNAMED_PLACE

/** A pin's diameter, by area, so a place with four times the recordings looks four times as big. */
function pinSize(count: number, most: number): number {
  return Math.round(PIN_MIN + (PIN_MAX - PIN_MIN) * Math.sqrt(count / Math.max(most, 1)))
}

/**
 * A pin as a button: a circle in the places color, sized by the place's count, with the count
 * inside. MapKit draws it at the place, centered on the spot.
 */
function pinElement(place: RecordingPlace, size: number, onSelect: () => void): HTMLElement {
  const pin = document.createElement('button')
  pin.type = 'button'
  pin.textContent = place.count.toLocaleString('en-US')
  pin.setAttribute('aria-label', rankedRowLabel(placeName(place), countRecordings(place.count)))
  pin.setAttribute('aria-pressed', 'false')
  pin.className =
    't-caption t-num flex items-center justify-center rounded-full font-semibold transition-shadow'
  Object.assign(pin.style, {
    width: `${size}px`,
    height: `${size}px`,
    background: 'var(--stats-places)',
    color: 'var(--surface)',
  })
  pin.addEventListener('click', onSelect)
  return pin
}

/** Pins every place on `map` and fits the map to them, returning a call that takes them away. */
function pinPlaces(
  mapkit: MapKit,
  map: MapKitMap,
  places: readonly RecordingPlace[],
  onSelect: (key: string) => void,
  pins: Map<string, HTMLElement>,
): () => void {
  const most = Math.max(...places.map((place) => place.count))
  const annotations = places.map((place) => {
    const size = pinSize(place.count, most)
    const element = pinElement(place, size, () => onSelect(place.key))
    pins.set(place.key, element)
    return map.addAnnotation(
      new mapkit.Annotation(new mapkit.Coordinate(place.lat, place.lon), () => element, {
        anchorOffset: new DOMPoint(0, size / 2),
        calloutEnabled: false,
      }),
    )
  })
  map.showItems(annotations, {
    animate: false,
    padding: new mapkit.Padding(FIT_PADDING, FIT_PADDING, FIT_PADDING, FIT_PADDING),
    minimumSpan: new mapkit.CoordinateSpan(MINIMUM_SPAN_DEGREES, MINIMUM_SPAN_DEGREES),
  })
  return () => {
    pins.clear()
    for (const annotation of annotations) map.removeAnnotation(annotation)
  }
}

/** Marks the selected pin pressed, with a ring in the primary text color apart from the focus outline. */
function markSelectedPin(pins: ReadonlyMap<string, HTMLElement>, selectedKey: string | null) {
  for (const [key, pin] of pins) {
    const isSelected = key === selectedKey
    pin.setAttribute('aria-pressed', String(isSelected))
    pin.style.boxShadow = isSelected
      ? '0 0 0 2px var(--surface), 0 0 0 4px var(--text-primary)'
      : ''
  }
}

/**
 * Where the period's recordings were made: a map with a pin per place, sized by its recordings
 * and showing their count, fitted to every pin. Selecting a pin shows its name and count under
 * the map. Render it only when a recording in the period has a place.
 */
export function Places({ places }: { places: readonly RecordingPlace[] }) {
  const { mapkit, status } = useMapKitState()
  const scheme = useScheme()
  const element = useRef<HTMLDivElement>(null)
  const map = useRef<MapKitMap | null>(null)
  const pins = useRef(new Map<string, HTMLElement>())
  const [failed, setFailed] = useState(false)
  const [selectedKey, setSelectedKey] = useState<string | null>(null)
  const selected = places.find((place) => place.key === selectedKey) ?? null

  // One map per scheme; new places move the pins rather than drawing a new map.
  useEffect(() => {
    if (!mapkit || !element.current || failed) return
    let made: MapKitMap
    try {
      made = new mapkit.Map(element.current, {
        ...mapOptions(scheme),
        isScrollEnabled: false,
        isZoomEnabled: false,
        showsZoomControl: false,
      })
    } catch {
      // Deferred so the effect makes no synchronous state write.
      queueMicrotask(() => setFailed(true))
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
  }, [mapkit, scheme, failed])

  useEffect(() => {
    const shown = map.current
    if (!mapkit || !shown || places.length === 0) return
    const pinned = pins.current
    try {
      // A second press on the selected pin clears the selection.
      const toggle = (key: string) => setSelectedKey((current) => (current === key ? null : key))
      const unpin = pinPlaces(mapkit, shown, places, toggle, pinned)
      return () => {
        try {
          unpin()
        } catch {
          // A map that cannot be cleared has nothing left to lose.
        }
      }
    } catch {
      queueMicrotask(() => setFailed(true))
    }
  }, [mapkit, scheme, failed, places])

  useEffect(() => markSelectedPin(pins.current, selectedKey), [selectedKey, places, mapkit, scheme])

  const message = useMapMessage(status, failed)
  const readout = selected ? (
    <>
      <span className="t-body font-semibold">{placeName(selected)}</span>
      <span className="t-secondary text-secondary t-num">{countRecordings(selected.count)}</span>
    </>
  ) : null
  return (
    <StatsCard
      icon={MapPin}
      color="places"
      title={PLACES_HEADER}
      headline={placesHeadline(places.length)}
      secondary={PLACES_LINE}
    >
      {message ? (
        <MapMessage message={message} height={MAP_HEIGHT} />
      ) : (
        mapkit &&
        !failed && (
          <div
            ref={element}
            className="ph-no-capture w-full overflow-hidden rounded-lg"
            style={{ height: MAP_HEIGHT }}
          />
        )
      )}
      <p role="status" className="flex min-h-(--size-row) items-center justify-between gap-3">
        {readout}
      </p>
    </StatsCard>
  )
}
