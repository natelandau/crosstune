import { Minus, Plus } from 'lucide-react'
import { useCallback, useEffect, useImperativeHandle, useRef, useState, type Ref } from 'react'
import { useReducedMotionConfig } from 'motion/react'
import { groupPins, pinLevel, type PinInput } from '../../../domain/pinGroups'
import type { PlaceOfRecordings } from '../../../domain/recordingPlaces'
import {
  reportMapDrawError,
  type MapKit,
  type MapKitMap,
  type MapKitMapOptions,
} from '../../../platform/mapkit'
import { useScheme } from '../../../theme/useScheme'
import { Button } from '../../../ui/Button'
import { IconButton } from '../../../ui/IconButton'
import { MapMessage, useMapKitMap } from '../../../ui/LocationMap'
import { worldRegion } from '../../../ui/mapRegion'
import {
  heldDevicePoint,
  heldMapRegion,
  holdDevicePoint,
  holdMapRegion,
  stopFollowingOpenPin,
  type DevicePoint,
  type MapArea,
} from '../../../ui/mapRegionSession'
import { useElementSize } from '../../../ui/useElementSize'
import { useLatest } from '../../../ui/useLatest'
import { withoutLocationLabel, ZOOM_IN, ZOOM_OUT } from '../recordingsCopy'
import { FLOATING } from './floating'
import { MapControls, type MapControlsHandle } from './MapControls'
import {
  areaOfFrame,
  frameAll,
  frameGroup,
  frameOfRegion,
  frameToShow,
  isInView,
  zoomFrame,
  type MapBox,
  type MapFrame,
  type MapSize,
  type MapSpace,
} from './mapFraming'
import { MapPins } from './MapPin'
import { markPosition } from './positionMark'
import { WithoutLocationLabel } from './WithoutLocationLabel'

export interface RecordingsMapHandle {
  /** Focuses the pin of a place, such as one that has closed. False when no pin stands for it. */
  focusPin: (key: string) => boolean
}

export interface RecordingsMapProps {
  ref?: Ref<RecordingsMapHandle>
  /** The places of the recordings that pass the search and filters. */
  places: readonly PlaceOfRecordings[]
  /** The search and filters behind `places`, as text. Only a change to it can fit the map again. */
  narrowing: string
  /** The key of the open place, or null. */
  openKey: string | null
  /** A press on a place gives its key. A press on the empty map gives null. */
  onOpen: (key: string | null) => void
  /** How many recordings that pass have no location, for the button that says so. 0 leaves it out. */
  withoutLocation: number
  onShowWithoutLocation: () => void
  /** The screen's buttons over the map's top corner, which pins and the map's controls stay clear of. */
  toolbar: HTMLElement | null
  /** What the musician points with. Only a pointer, which cannot pinch, gets zoom buttons. */
  controls: 'pointer' | 'touch'
  /** How much of the map's foot a panel covers, in points. */
  inset: number
}

const OPTIONS: MapKitMapOptions = {
  mapType: 'mutedStandard',
  showsPointsOfInterest: false,
  showsZoomControl: false,
}

/** One press of a zoom button halves or doubles what shows. */
const ZOOM_STEP = 2

/** Keeps the level steady while a drag changes the region's width by a rounding error. */
const LEVEL_ROUNDING = 1 + 1e-6

/** The gap between the map's edges and what floats over it, in points. */
const EDGE_GAP_PT = 12

const levelOf = ({ worldWidthPt }: MapFrame) => pinLevel(worldWidthPt * LEVEL_ROUNDING)

const regionOf = (mapkit: MapKit, area: MapArea) =>
  new mapkit.CoordinateRegion(
    new mapkit.Coordinate(area.latitude, area.longitude),
    new mapkit.CoordinateSpan(area.latitudeDelta, area.longitudeDelta),
  )

const pinInput = ({ key, lat, lon, recordingIds }: PlaceOfRecordings): PinInput => ({
  key,
  lat,
  lon,
  count: recordingIds.length,
})

/** Where `element` is on the map, or nothing for one that is not drawn. */
function boxOn(host: HTMLElement, element: HTMLElement | null): MapBox[] {
  if (!element) return []
  const from = host.getBoundingClientRect()
  const { left, top, right, bottom } = element.getBoundingClientRect()
  return [
    {
      left: left - from.left,
      top: top - from.top,
      right: right - from.left,
      bottom: bottom - from.top,
    },
  ]
}

/** The map's present state, which no render reads. */
interface LiveMap {
  mapkit: MapKit
  map: MapKitMap
  pins: MapPins
  /** The places the pins stand for, or null before the first ones. */
  places: readonly PlaceOfRecordings[] | null
  /** The level the pins are grouped for, or null before the first ones. */
  level: number | null
  isMoving: boolean
  /** Where a move that has not finished ends. */
  target: MapFrame | null
  /** Where to go once that move ends, since MapKit drops a region set during its animation. */
  next: MapFrame | null
  /** Whether drawing on it threw, so the unavailable message is about to take its place. */
  hasFailed: boolean
}

/** What the map shows, or will show once it stops moving. */
const frameNow = ({ next, target, map }: LiveMap, space: MapSize) =>
  next ?? target ?? frameOfRegion(map.region, space)

/**
 * The map of where recordings were made: a pin for each place, and one for places too near each
 * other to press apart. It opens on every place, then stays where the musician leaves it, also
 * while the screen is away. It fills its parent.
 */
export function RecordingsMap({
  ref,
  places,
  narrowing,
  openKey,
  onOpen,
  withoutLocation,
  onShowWithoutLocation,
  toolbar,
  controls,
  inset,
}: RecordingsMapProps) {
  // A new scheme tries a failed map again.
  const { mapkit, scheme, element, map, isShown, fail, message } = useMapKitMap(
    useScheme(),
    OPTIONS,
  )
  const host = useRef<HTMLDivElement>(null)
  const { width, height } = useElementSize(host)
  const hasSize = width > 0 && height > 0
  const live = useRef<LiveMap | null>(null)
  const withoutLocationButton = useRef<HTMLDivElement>(null)
  const corner = useRef<HTMLDivElement>(null)
  const mapControls = useRef<MapControlsHandle>(null)
  const spaceRef = useLatest({ width, height, inset })
  // Through a ref, since a turn of the phone must not draw the pins and listeners anew.
  const toolbarRef = useLatest(toolbar)
  /** The map's space with its controls, measured now, since their size follows the text size. */
  const spaceNow = useCallback(
    (): MapSpace => ({
      ...spaceRef.current,
      controls: host.current
        ? [
            ...boxOn(host.current, withoutLocationButton.current),
            ...boxOn(host.current, corner.current),
            ...boxOn(host.current, toolbarRef.current),
          ]
        : [],
    }),
    [spaceRef, toolbarRef],
  )
  useImperativeHandle(
    ref,
    () => ({ focusPin: (key) => live.current?.pins.focusPin(key) ?? false }),
    [],
  )
  const placesRef = useLatest(places)
  const onOpenRef = useLatest(onOpen)
  const reduceMotionRef = useLatest(useReducedMotionConfig() ?? false)

  /**
   * Runs what draws on or moves the map. A throw, from MapKit or this code, is reported and shows
   * the unavailable message. A map that failed takes no more work, so one failure sends one report.
   */
  const attempt = useCallback(
    (draw: () => void) => {
      const now = live.current
      if (now?.hasFailed) return
      try {
        draw()
      } catch (error) {
        if (now) now.hasFailed = true
        reportMapDrawError('drawing the recordings map', error)
        fail()
      }
    },
    [fail],
  )

  const regroup = useCallback(
    (level: number) => {
      const now = live.current
      if (!now) return
      const shown = placesRef.current
      // Such as when the map shows again.
      if (now.places === shown && now.level === level) return
      // Largest first, which is the order that focus follows.
      const groups = groupPins(shown.map(pinInput), level).toSorted((a, b) => b.count - a.count)
      now.places = shown
      now.level = level
      now.pins.draw(groups, shown, level)
    },
    [placesRef],
  )

  const startMove = useCallback(
    (frame: MapFrame, animate = true) => {
      const now = live.current
      if (!now) return
      if (now.target) {
        now.next = frame
        return
      }
      now.map.setRegionAnimated(
        regionOf(now.mapkit, areaOfFrame(frame, spaceRef.current)),
        animate && !reduceMotionRef.current,
      )
      // A move that changes nothing, such as past the closest zoom, never starts.
      now.target = now.isMoving ? frame : null
    },
    [spaceRef, reduceMotionRef],
  )

  /** Moves the map for any reason but to show the open pin, which can then leave the view. */
  const moveTo = useCallback(
    (frame: MapFrame, animate = true) => {
      stopFollowingOpenPin()
      startMove(frame, animate)
    },
    [startMove],
  )

  /** Brings the pin that stands for the place into view, alone or in a group. */
  const showPin = useCallback(
    (key: string) => {
      const now = live.current
      if (!now) return
      const space = spaceNow()
      const from = frameNow(now, space)
      // A zoom that still runs ends with other pins than the ones drawn now.
      const groups = groupPins(placesRef.current.map(pinInput), levelOf(from))
      const group = groups.find(({ members }) => members.includes(key))
      const frame = group && frameToShow(group, from, space)
      if (!frame) return
      const openKey = heldMapRegion()?.openKey ?? null
      if (openKey !== null && group.members.includes(openKey)) startMove(frame)
      else moveTo(frame)
    },
    [startMove, moveTo, spaceNow, placesRef],
  )

  // The map's listeners and pins, for as long as it is drawn.
  useEffect(() => {
    const shown = map.current
    const box = element.current
    if (!mapkit || !shown || !box) return
    const pins = new MapPins(mapkit, shown, box, {
      onPress: (group) => {
        const [only, ...others] = group.members
        if (only === undefined) return
        if (others.length === 0) return onOpenRef.current(only)
        const members = new Set(group.members)
        const inputs = placesRef.current.filter(({ key }) => members.has(key)).map(pinInput)
        attempt(() => moveTo(frameGroup(inputs, spaceNow())))
      },
      onKeyboardFocus: (group) => {
        // The browser scrolls the map's own box to reach a pin outside it. The map moves instead.
        const pin = document.activeElement
        for (let at = pin?.parentElement; at && at !== box.parentElement; at = at.parentElement) {
          at.scrollTo(0, 0)
        }
        attempt(() => showPin(group.members[0]!))
      },
    })
    const now: LiveMap = {
      mapkit,
      map: shown,
      pins,
      places: null,
      level: null,
      isMoving: false,
      target: null,
      next: null,
      hasFailed: false,
    }
    live.current = now
    const onMusicianMove = () => {
      now.next = null
      stopFollowingOpenPin()
    }
    const onMoveStart = () => {
      now.isMoving = true
    }
    const onMoveEnd = () => {
      now.isMoving = false
      now.target = null
      // A hidden map has no size to measure a zoom by. The next move waits until it shows again.
      if (spaceRef.current.width === 0) return
      const { next } = now
      now.next = null
      // After MapKit has reported the whole end of this move.
      if (next) {
        queueMicrotask(() => {
          if (live.current === now) attempt(() => startMove(next))
        })
      }
      const { center, span } = shown.region
      const held = heldMapRegion()
      if (held) holdMapRegion({ ...held, area: { ...center, ...span } })
      if (now.level === null) return
      const level = levelOf(frameNow(now, spaceRef.current))
      if (level !== now.level) attempt(() => regroup(level))
    }
    const onTapMap = () => onOpenRef.current(null)
    attempt(() => {
      const held = heldMapRegion()
      shown.setRegionAnimated(held ? regionOf(mapkit, held.area) : worldRegion(mapkit), false)
      shown.addEventListener('region-change-start', onMoveStart)
      shown.addEventListener('region-change-end', onMoveEnd)
      shown.addEventListener('scroll-start', onMusicianMove)
      shown.addEventListener('zoom-start', onMusicianMove)
      shown.addEventListener('single-tap', onTapMap)
    })
    return () => {
      live.current = null
      try {
        shown.removeEventListener('region-change-start', onMoveStart)
        shown.removeEventListener('region-change-end', onMoveEnd)
        shown.removeEventListener('scroll-start', onMusicianMove)
        shown.removeEventListener('zoom-start', onMusicianMove)
        shown.removeEventListener('single-tap', onTapMap)
        pins.clear()
      } catch {
        // A map that cannot be cleared has nothing left to lose.
      }
    }
  }, [
    mapkit,
    scheme,
    isShown,
    element,
    map,
    attempt,
    regroup,
    startMove,
    moveTo,
    showPin,
    onOpenRef,
    placesRef,
    spaceRef,
    spaceNow,
  ])

  // New places replace the pins. They move the map only after a change to the search or filters that
  // leaves no pin in view, so a sync never moves it under the musician.
  useEffect(() => {
    const now = live.current
    if (!mapkit || !isShown || !hasSize || !now) return
    attempt(() => {
      // A move that waited while the map was hidden.
      const { next } = now
      if (next && !now.target) {
        now.next = null
        startMove(next)
      }
      if (places.length > 0) {
        const held = heldMapRegion()
        const inputs = places.map(pinInput)
        const space = spaceNow()
        const frame = frameNow(now, space)
        const showsAny = () =>
          groupPins(inputs, levelOf(frame)).some((pin) => isInView(pin, frame, space))
        if (!held || (held.narrowing !== narrowing && !showsAny())) {
          moveTo(frameAll(inputs, space), held !== null)
        }
        holdMapRegion({
          area: areaOfFrame(frameNow(now, space), space),
          narrowing,
          openKey: held?.openKey ?? null,
          followsOpenPin: heldMapRegion()?.followsOpenPin ?? false,
        })
      }
      regroup(levelOf(frameOfRegion(now.map.region, spaceRef.current)))
    })
  }, [
    places,
    narrowing,
    mapkit,
    scheme,
    isShown,
    hasSize,
    attempt,
    startMove,
    moveTo,
    regroup,
    spaceRef,
    spaceNow,
  ])

  const isDrawn = isShown && hasSize

  useEffect(() => {
    live.current?.pins.markOpen(openKey)
  }, [openKey, isDrawn, scheme])

  // A place that opens, or a panel that grows over its pin, brings the pin back into view. A pin
  // that another move of the map has taken away since then stays away.
  const arePlacesRead = places.length > 0
  useEffect(() => {
    // Before the places are read, no place is open yet, and one can be about to come back.
    if (!isDrawn || !arePlacesRead) return
    const held = heldMapRegion()
    if (!held) return
    const followsOpenPin = held.openKey === openKey ? held.followsOpenPin : openKey !== null
    holdMapRegion({ ...held, openKey, followsOpenPin })
    if (openKey === null || !followsOpenPin) return
    attempt(() => showPin(openKey))
  }, [openKey, inset, isDrawn, arePlacesRead, attempt, showPin])

  const [devicePoint, setDevicePoint] = useState(heldDevicePoint)
  const moveToPoint = useCallback(
    (point: DevicePoint) =>
      attempt(() => moveTo(frameAll([{ key: '', ...point, count: 0 }], spaceNow()))),
    [attempt, moveTo, spaceNow],
  )
  const pointToShow = useRef<DevicePoint | null>(null)
  const showDevicePoint = (point: DevicePoint) => {
    holdDevicePoint(point)
    setDevicePoint(point)
    // A hidden map has no size to fit a view to, so it moves when it shows again.
    if (spaceRef.current.width === 0) pointToShow.current = point
    else moveToPoint(point)
  }
  useEffect(() => {
    const point = pointToShow.current
    if (!isDrawn || !point) return
    pointToShow.current = null
    moveToPoint(point)
  }, [isDrawn, moveToPoint])
  useEffect(() => {
    const shown = map.current
    if (!mapkit || !isShown || !shown || !devicePoint) return
    let unmark: (() => void) | undefined
    attempt(() => {
      unmark = markPosition(mapkit, shown, devicePoint)
    })
    return () => {
      try {
        unmark?.()
      } catch {
        // A map that cannot be cleared has nothing left to lose.
      }
    }
  }, [devicePoint, mapkit, scheme, isShown, map, attempt])

  const zoomBy = (factor: number) => {
    const now = live.current
    if (!now) return
    attempt(() => moveTo(zoomFrame(frameNow(now, spaceRef.current), factor, spaceRef.current)))
  }

  return (
    <div ref={host} className="relative size-full overflow-hidden">
      {/* Before the map, so the keyboard reaches the controls without passing every pin. */}
      <MapControls
        ref={mapControls}
        isMapShown={isShown}
        isUnderToolbar={toolbar !== null}
        onPosition={showDevicePoint}
        // Above the panel, so the note's button can always be reached.
        noteMaxHeight={Math.max(0, height - inset - 2 * EDGE_GAP_PT)}
        leading={
          withoutLocation > 0 && (
            <div ref={withoutLocationButton} className={`pointer-events-auto ${FLOATING}`}>
              <Button
                variant="text"
                label={withoutLocationLabel(withoutLocation)}
                shownLabel={
                  <WithoutLocationLabel count={withoutLocation} className="text-primary" />
                }
                onPress={onShowWithoutLocation}
              />
            </div>
          )
        }
        trailingRef={corner}
        trailing={
          controls === 'pointer' &&
          isShown && (
            <div className={`flex flex-col ${FLOATING}`}>
              <IconButton icon={Plus} label={ZOOM_IN} onPress={() => zoomBy(ZOOM_STEP)} />
              <IconButton icon={Minus} label={ZOOM_OUT} onPress={() => zoomBy(1 / ZOOM_STEP)} />
            </div>
          )
        }
      />
      {message !== null && <MapMessage message={message} height={`calc(100% - ${inset}px)`} />}
      {isShown && (
        <div
          ref={element}
          className="ph-no-capture isolate size-full"
          onPointerDown={() => mapControls.current?.dismiss()}
        />
      )}
    </div>
  )
}
