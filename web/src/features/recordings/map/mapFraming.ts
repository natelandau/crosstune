import {
  CLOSEST_LEVEL,
  mapPoint,
  PIN_JOIN_PT,
  splitLevel,
  worldWidthAt,
  type MapPoint,
  type PinGroup,
  type PinInput,
} from '../../../domain/pinGroups'
import { clamp } from '../../../math'
import type { MapKitRegion } from '../../../platform/mapkit'
import type { MapArea } from '../../../ui/mapRegionSession'

/** What a map shows: the point at its center, and how wide the whole world is at its zoom. */
export interface MapFrame {
  center: MapPoint
  worldWidthPt: number
}

/** A box on the map, in points from its top left. */
export interface MapBox {
  left: number
  top: number
  right: number
  bottom: number
}

/** The map's own size, in points. */
export interface MapSize {
  width: number
  height: number
}

/** The map's own size and what covers it, in points. */
export interface MapSpace extends MapSize {
  /** How much of the map's foot a panel covers. */
  inset: number
  /** The buttons over the map's top corners. */
  controls: readonly MapBox[]
}

/** A pin where the map draws it: its coordinates, then the offset in points. */
type DrawnPin = Pick<PinGroup, 'lat' | 'lon' | 'offset'>

/** Room between the outer pins and the edge when the map fits them all. */
const FIT_PADDING_PT = 56
/** Room at the foot of the view, tall enough for Apple's mark and a name of one line. */
const FIT_FOOT_PADDING_PT = 72
/** Room between the edge and a pin the map moves to show, so the whole pin is in view. */
const PIN_ROOM_PT = PIN_JOIN_PT
/** The least ground the first view spans, in degrees, so one place shows the streets around it. */
const MINIMUM_SPAN_DEGREES = 0.02
/** Aims a little past a level, since rounding on the way through MapKit can land just short. */
const PAST_LEVEL = 1.01
/**
 * MapKit gives a map as wide as the whole world a span of 0, or a rounding error, not 360. Its
 * closest zoom spans far more than this.
 */
const WHOLE_WORLD_SPAN_DEGREES = 1e-6

/** The way from `from` to `to` across the map, the short way around the world. */
const across = (from: number, to: number) => ((((to - from + 0.5) % 1) + 1) % 1) - 0.5

const clearHeight = ({ height, inset }: Omit<MapSpace, 'controls'>) => Math.max(0, height - inset)

/** How far the middle of the uncovered part sits above the map's center, in points. */
const clearRise = (space: Omit<MapSpace, 'controls'>) => (space.height - clearHeight(space)) / 2

export function frameOfRegion({ center, span }: MapKitRegion, { width }: MapSize): MapFrame {
  const degrees = span.longitudeDelta < WHOLE_WORLD_SPAN_DEGREES ? 360 : span.longitudeDelta
  return {
    center: mapPoint(center.latitude, center.longitude),
    worldWidthPt: (width * 360) / degrees,
  }
}

const latitudeAt = (y: number) => (Math.atan(Math.sinh((0.5 - y) * 2 * Math.PI)) * 180) / Math.PI

export function areaOfFrame({ center, worldWidthPt }: MapFrame, space: MapSize): MapArea {
  const halfHeight = space.height / worldWidthPt / 2
  return {
    latitude: latitudeAt(center.y),
    longitude: across(0.5, center.x) * 360,
    latitudeDelta: latitudeAt(center.y - halfHeight) - latitudeAt(center.y + halfHeight),
    longitudeDelta: Math.min(360, (space.width * 360) / worldWidthPt),
  }
}

/** The frame that puts `point` in the middle of the part of the map above the panel. */
const centeredOn = (
  point: MapPoint,
  worldWidthPt: number,
  space: Omit<MapSpace, 'controls'>,
): MapFrame => ({
  center: { x: point.x, y: point.y + clearRise(space) / worldWidthPt },
  worldWidthPt,
})

/** The smallest box around the points, which can cross longitude 180. */
function boxAround(points: readonly MapPoint[]): {
  center: MapPoint
  width: number
  height: number
} {
  const xs = points.map(({ x }) => x).toSorted((a, b) => a - b)
  // The box leaves out the widest empty stretch, which is often the one across longitude 180.
  let west = xs[0]!
  let gap = xs[0]! + 1 - xs.at(-1)!
  for (let i = 1; i < xs.length; i++) {
    const between = xs[i]! - xs[i - 1]!
    if (between > gap) {
      gap = between
      west = xs[i]!
    }
  }
  const ys = points.map(({ y }) => y)
  const top = ys.reduce((a, b) => Math.min(a, b))
  const bottom = ys.reduce((a, b) => Math.max(a, b))
  const width = 1 - gap
  return {
    center: { x: (west + width / 2) % 1, y: (top + bottom) / 2 },
    width,
    height: bottom - top,
  }
}

/**
 * How far in from each edge the outer pins stay when the map fits them all. A control moves in
 * the edge that gives up less of the map.
 */
function fitPadding({ width, controls }: MapSpace) {
  const padding = { left: FIT_PADDING_PT, right: FIT_PADDING_PT, top: FIT_PADDING_PT }
  for (const { left, right, bottom } of controls) {
    const depths = { left: right, right: width - left, top: bottom }
    const side = (['top', 'left', 'right'] as const).reduce((a, b) =>
      depths[b] < depths[a] ? b : a,
    )
    padding[side] = Math.max(padding[side], depths[side] + PIN_JOIN_PT / 2)
  }
  return { ...padding, bottom: FIT_FOOT_PADDING_PT }
}

/** How wide the world is at the closest zoom that fits the box. No limit for a box of one point. */
function fit(box: ReturnType<typeof boxAround>, space: MapSpace): number {
  const { left, right, top, bottom } = fitPadding(space)
  return Math.min(
    Math.max(PIN_JOIN_PT, space.width - left - right) / box.width,
    Math.max(PIN_JOIN_PT, clearHeight(space) - top - bottom) / box.height,
  )
}

/** The middle for `content` nearest the middle of `length`, inside the padding if it fits. */
function middleOf(content: number, length: number, before: number, after: number): number {
  const first = before + content / 2
  const last = length - after - content / 2
  return first > last ? (first + last) / 2 : clamp(length / 2, first, last)
}

/** The frame that shows the box at a zoom, in the middle unless a control is in the way. */
function frameBox(
  box: ReturnType<typeof boxAround>,
  worldWidthPt: number,
  space: MapSpace,
): MapFrame {
  const { left, right, top, bottom } = fitPadding(space)
  const x = middleOf(box.width * worldWidthPt, space.width, left, right)
  const y = middleOf(box.height * worldWidthPt, clearHeight(space), top, bottom)
  return {
    center: {
      x: box.center.x + (space.width / 2 - x) / worldWidthPt,
      y: box.center.y + (space.height / 2 - y) / worldWidthPt,
    },
    worldWidthPt,
  }
}

/** How wide the world is at MapKit's widest zoom: the first whole level that fills the map. */
const widestWorld = ({ width, height }: MapSize) =>
  worldWidthAt(Math.max(0, Math.ceil(Math.log2(Math.max(width, height) / worldWidthAt(0)))))

/**
 * The view that shows every place, or the one with the most recordings when they are too far
 * apart for the widest zoom, whose middle can be an empty ocean. `places` is never empty.
 */
export function frameAll(places: readonly PinInput[], space: MapSpace): MapFrame {
  const box = boxAround(places.map(({ lat, lon }) => mapPoint(lat, lon)))
  const latitude = latitudeAt(box.center.y)
  const half = MINIMUM_SPAN_DEGREES / 2
  const minimumHeight = mapPoint(latitude - half, 0).y - mapPoint(latitude + half, 0).y
  const closest = Math.min(
    (space.width * 360) / MINIMUM_SPAN_DEGREES,
    Math.max(PIN_JOIN_PT, clearHeight(space)) / minimumHeight,
  )
  const fitted = Math.min(fit(box, space), closest)
  const widest = widestWorld(space)
  if (fitted >= widest) return frameBox(box, fitted, space)
  const frame = frameBox(box, widest, space)
  const showsAll = places.every(({ lat, lon }) =>
    isInView({ lat, lon, offset: { x: 0, y: 0 } }, frame, space),
  )
  if (showsAll) return frame
  const largest = places.reduce((a, b) => (b.count > a.count ? b : a))
  return frameBox(boxAround([mapPoint(largest.lat, largest.lon)]), widest, space)
}

/** The view a press on a group goes to: around its places, and close enough to split them. */
export function frameGroup(members: readonly PinInput[], space: MapSpace): MapFrame {
  const box = boxAround(members.map(({ lat, lon }) => mapPoint(lat, lon)))
  const widest = worldWidthAt(splitLevel(members)) * PAST_LEVEL
  const closest = worldWidthAt(CLOSEST_LEVEL) * PAST_LEVEL
  return frameBox(box, Math.min(closest, Math.max(widest, fit(box, space))), space)
}

/** `frame` zoomed by `factor` around the middle of the uncovered part of the map. */
export function zoomFrame(
  { center, worldWidthPt }: MapFrame,
  factor: number,
  space: Omit<MapSpace, 'controls'>,
) {
  const middle = { x: center.x, y: center.y - clearRise(space) / worldWidthPt }
  return centeredOn(middle, worldWidthPt * factor, space)
}

/** Where a pin is on the map, in points from the top left. */
function screenPoint(pin: DrawnPin, frame: MapFrame, { width, height }: MapSize) {
  const point = mapPoint(pin.lat, pin.lon)
  return {
    x: width / 2 + across(frame.center.x, point.x) * frame.worldWidthPt + pin.offset.x,
    y: height / 2 + (point.y - frame.center.y) * frame.worldWidthPt + pin.offset.y,
  }
}

/** Whether a control covers any of `reach` points around a spot. */
const isUnder = (x: number, y: number, reach: number, controls: readonly MapBox[]) =>
  controls.some(
    ({ left, right, top, bottom }) =>
      x > left - reach && x < right + reach && y > top - reach && y < bottom + reach,
  )

/** Whether the pin's middle is in a part of the map that nothing covers. */
export function isInView(pin: DrawnPin, frame: MapFrame, space: MapSpace): boolean {
  const { x, y } = screenPoint(pin, frame, space)
  const isInside = x >= 0 && x <= space.width && y >= 0 && y <= clearHeight(space)
  return isInside && !isUnder(x, y, 0, space.controls)
}

/** The nearest place to `at` that is `PIN_ROOM_PT` inside `length`, or its middle when short. */
function placeInside(at: number, length: number): number {
  const room = Math.min(PIN_ROOM_PT, length / 2)
  return clamp(at, room, length - room)
}

/** The nearest spot to `at` where nothing covers any of a pin. */
function clearSpot(at: MapPoint, space: MapSpace): MapPoint {
  const reach = PIN_JOIN_PT / 2
  const inside = {
    x: placeInside(at.x, space.width),
    y: placeInside(at.y, clearHeight(space)),
  }
  // The nearest clear spot is level with this one, or beside or under a control.
  const xs = space.controls.flatMap(({ left, right }) => [left - reach, right + reach])
  const ys = space.controls.map(({ bottom }) => bottom + reach)
  const spots = [inside.x, ...xs].flatMap((x) =>
    [inside.y, ...ys].map((y) => ({
      x: placeInside(x, space.width),
      y: placeInside(y, clearHeight(space)),
    })),
  )
  const distance = ({ x, y }: MapPoint) => Math.hypot(x - at.x, y - at.y)
  return (
    spots
      .filter(({ x, y }) => !isUnder(x, y, reach, space.controls))
      .reduce<MapPoint | null>((a, b) => (a && distance(a) <= distance(b) ? a : b), null) ?? inside
  )
}

/** `frame` moved only as far as shows the whole pin, or null when no move is needed. */
export function frameToShow(pin: DrawnPin, frame: MapFrame, space: MapSpace): MapFrame | null {
  // Under a panel this tall there is nowhere to show it.
  if (clearHeight(space) < PIN_JOIN_PT) return null
  const at = screenPoint(pin, frame, space)
  const to = clearSpot(at, space)
  if (Math.hypot(to.x - at.x, to.y - at.y) < 1) return null
  return {
    center: {
      x: frame.center.x - (to.x - at.x) / frame.worldWidthPt,
      y: frame.center.y - (to.y - at.y) / frame.worldWidthPt,
    },
    worldWidthPt: frame.worldWidthPt,
  }
}

/** A pin with its name under it, in points. */
export interface NamedPin {
  pin: DrawnPin
  /** The circle's width. */
  size: number
  /** The size of its name, or null for a pin that shows none. */
  name: { width: number; height: number } | null
}

/** The gap between a circle and the name under it. */
export const NAME_GAP_PT = 2

/**
 * Which pins have room for their name at a zoom level, by index. A name covers no pin and no
 * other name, and an earlier pin's name comes first. A level is its widest zoom, so a name that
 * fits there fits until the level changes.
 */
export function pinsWithNameRoom(pins: readonly NamedPin[], level: number): Set<number> {
  const worldWidthPt = worldWidthAt(level)
  /** A box by the middle of its top edge, the middle as a fraction of the world's width. */
  type Box = { x: number; top: number; width: number; height: number }
  const overlap = (a: Box, b: Box) =>
    Math.abs(across(a.x, b.x)) * worldWidthPt < (a.width + b.width) / 2 &&
    a.top < b.top + b.height &&
    b.top < a.top + a.height
  const circles = pins.map(({ pin, size }): Box => {
    const point = mapPoint(pin.lat, pin.lon)
    return {
      x: point.x + pin.offset.x / worldWidthPt,
      top: point.y * worldWidthPt + pin.offset.y - size / 2,
      width: size,
      height: size,
    }
  })
  const names: Box[] = []
  const withRoom = new Set<number>()
  pins.forEach(({ size, name }, index) => {
    if (!name) return
    const circle = circles[index]!
    const shown = { x: circle.x, top: circle.top + size + NAME_GAP_PT, ...name }
    if (circles.some((other) => other !== circle && overlap(shown, other))) return
    if (names.some((other) => overlap(shown, other))) return
    names.push(shown)
    withRoom.add(index)
  })
  return withRoom
}
