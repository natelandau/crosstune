import { MapPin } from 'lucide-react'
import { useEffect, useRef, useState } from 'react'
import { animate, useReducedMotionConfig, type AnimationPlaybackControls } from 'motion/react'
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
  SUMMARY_SEPARATOR,
  UNNAMED_PLACE,
} from '../copy'
import type { Period, RecordingPlace } from '../types'
import { DRAW_TRANSITION, useCardDrawIn } from '../useDrawIn'
import { useLatest } from '../../../ui/useLatest'
import { DURATION, EASE_CSS } from '../../../theme/motion'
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

/** A placed pin: the button MapKit positions, and the circle inside it that scales. */
interface Pin {
  button: HTMLElement
  /** Scaled in place of the button, whose transform MapKit may own. */
  face: HTMLElement
  size: number
  count: number
}

/**
 * A pin as a button sized by the place's count, holding a circle in the places color with the
 * count inside. MapKit draws it at the place, centered on the spot.
 */
function pinElement(place: RecordingPlace, size: number, onSelect: () => void): Pin {
  const button = document.createElement('button')
  button.type = 'button'
  button.setAttribute('aria-label', rankedRowLabel(placeName(place), countRecordings(place.count)))
  button.setAttribute('aria-pressed', 'false')
  button.className = 'rounded-full transition-shadow'
  Object.assign(button.style, { width: `${size}px`, height: `${size}px` })
  const face = document.createElement('span')
  face.textContent = place.count.toLocaleString('en-US')
  face.className =
    't-caption t-num flex size-full items-center justify-center rounded-full font-semibold'
  Object.assign(face.style, { background: 'var(--stats-places)', color: 'var(--surface)' })
  button.append(face)
  button.addEventListener('click', onSelect)
  return { button, face, size, count: place.count }
}

/** Pins every place on `map`, filling `pins`, and fits the map to them. Returns a call that takes them away. */
function pinPlaces(
  mapkit: MapKit,
  map: MapKitMap,
  places: readonly RecordingPlace[],
  onSelect: (key: string) => void,
  pins: Map<string, Pin>,
): () => void {
  const most = Math.max(...places.map((place) => place.count))
  const annotations = places.map((place) => {
    const size = pinSize(place.count, most)
    const pin = pinElement(place, size, () => onSelect(place.key))
    pins.set(place.key, pin)
    return map.addAnnotation(
      new mapkit.Annotation(new mapkit.Coordinate(place.lat, place.lon), () => pin.button, {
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
    for (const annotation of annotations) map.removeAnnotation(annotation)
  }
}

interface PinMotion {
  /** The card's draw-in progress when the pins were placed. */
  drawIn: number
  reduceMotion: boolean
  /** The pins these replace, by place; empty for the first pins. */
  before: ReadonlyMap<string, Pin>
}

/**
 * Moves newly placed pins from their old size to their new one, scaling in a place that had no
 * pin. Under reduced motion a pin whose count changed fades in instead. While the card draws in,
 * its progress scales the pins, so they start at that scale. Returns the animations it started.
 */
function animatePins(
  pins: ReadonlyMap<string, Pin>,
  { drawIn, reduceMotion, before }: PinMotion,
): AnimationPlaybackControls[] {
  if (drawIn < 1) {
    for (const { face } of pins.values()) face.style.transform = `scale(${drawIn})`
    return []
  }
  if (reduceMotion) {
    if (before.size === 0) return []
    for (const [key, { face, count }] of pins) {
      if (before.get(key)?.count === count) continue
      face.animate({ opacity: [0, 1] }, { duration: DURATION.base * 1000, easing: EASE_CSS })
    }
    return []
  }
  return [...pins].flatMap(([key, { face, size }]) => {
    const from = (before.get(key)?.size ?? 0) / size
    return from === 1 ? [] : [animate(face, { scale: [from, 1] }, DRAW_TRANSITION)]
  })
}

/** Marks the selected pin pressed, with a ring in the primary text color apart from the focus outline. */
function markSelectedPin(pins: ReadonlyMap<string, Pin>, selectedKey: string | null) {
  for (const [key, { button }] of pins) {
    const isSelected = key === selectedKey
    button.setAttribute('aria-pressed', String(isSelected))
    button.style.boxShadow = isSelected
      ? '0 0 0 2px var(--surface), 0 0 0 4px var(--text-primary)'
      : ''
  }
}

const periodName = (period: Period) => (period.kind === 'year' ? String(period.year) : period.kind)

/**
 * Where the period's recordings were made: a map with a pin per place, sized by its recordings
 * and showing their count, fitted to every pin. Selecting a pin shows its name and count under
 * the map. Render it only when a recording in the period has a place. A new period clears the
 * selection.
 */
export function Places({ period, places }: { period: Period; places: readonly RecordingPlace[] }) {
  const [selectedKey, setSelectedKey] = useState<string | null>(null)
  const [selectionPeriod, setSelectionPeriod] = useState(periodName(period))
  if (selectionPeriod !== periodName(period)) {
    setSelectionPeriod(periodName(period))
    setSelectedKey(null)
  }
  const selected = places.find((place) => place.key === selectedKey) ?? null
  // "Fries · 2 recordings": the selected pin's name and count.
  const readout = selected
    ? [placeName(selected), countRecordings(selected.count)].join(SUMMARY_SEPARATOR)
    : ''
  return (
    <StatsCard
      icon={MapPin}
      color="places"
      title={PLACES_HEADER}
      headline={placesHeadline(places.length)}
      secondary={PLACES_LINE}
      announcement={readout}
    >
      <PlacesMap
        period={period}
        places={places}
        selectedKey={selectedKey}
        // A second press on the selected pin clears the selection.
        onToggle={(key) => setSelectedKey((current) => (current === key ? null : key))}
      />
      <p className="t-secondary text-secondary t-num min-h-lh">{readout}</p>
    </StatsCard>
  )
}

/**
 * The map and its pins, inside the card so the pins read its draw-in. The pins scale in as the
 * card draws in, and a new period moves each pin to its new size and retries a map that failed.
 */
function PlacesMap({
  period,
  places,
  selectedKey,
  onToggle,
}: {
  period: Period
  places: readonly RecordingPlace[]
  selectedKey: string | null
  onToggle: (key: string) => void
}) {
  const { mapkit, status } = useMapKitState()
  const scheme = useScheme()
  const element = useRef<HTMLDivElement>(null)
  const map = useRef<MapKitMap | null>(null)
  const pins = useRef(new Map<string, Pin>())
  const [failed, setFailed] = useState(false)
  const [failedPeriod, setFailedPeriod] = useState(periodName(period))
  if (failedPeriod !== periodName(period)) {
    setFailedPeriod(periodName(period))
    setFailed(false)
  }
  const drawIn = useCardDrawIn()
  const reduceMotion = useReducedMotionConfig() ?? false
  const pinMotionRef = useLatest({ drawIn, reduceMotion })
  const onToggleRef = useLatest(onToggle)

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
    const placed = pins.current
    try {
      const before = new Map(placed)
      placed.clear()
      const unpin = pinPlaces(mapkit, shown, places, (key) => onToggleRef.current(key), placed)
      const animations = animatePins(placed, { ...pinMotionRef.current, before })
      return () => {
        for (const animation of animations) animation.stop()
        try {
          unpin()
        } catch {
          // A map that cannot be cleared has nothing left to lose.
        }
      }
    } catch {
      queueMicrotask(() => setFailed(true))
    }
  }, [mapkit, scheme, failed, places, pinMotionRef, onToggleRef])

  useEffect(() => {
    for (const { face } of pins.current.values()) {
      face.style.transform = drawIn < 1 ? `scale(${drawIn})` : ''
    }
  }, [drawIn])

  useEffect(() => markSelectedPin(pins.current, selectedKey), [selectedKey, places, mapkit, scheme])

  const message = useMapMessage(status, failed)
  if (message) return <MapMessage message={message} height={MAP_HEIGHT} />
  if (!mapkit || failed) return null
  return (
    <div
      ref={element}
      className="ph-no-capture w-full overflow-hidden rounded-lg"
      style={{ height: MAP_HEIGHT }}
    />
  )
}
