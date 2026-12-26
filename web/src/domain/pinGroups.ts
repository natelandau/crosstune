import { clamp } from '../math'

export interface PinInput {
  key: string
  lat: number
  lon: number
  /** How many recordings the place holds. */
  count: number
}

export interface PinGroup {
  /** The keys of the places the pin stands for. */
  members: string[]
  lat: number
  lon: number
  count: number
  /** Where the pin is drawn from its point, in points, with `y` down. */
  offset: { x: number; y: number }
}

/** Two pins whose points are closer than this, in points, are drawn as one. */
export const PIN_JOIN_PT = 44
/** The level at which every place has its own pin. */
export const CLOSEST_LEVEL = 19

const WORLD_WIDTH_AT_LEVEL_0_PT = 256
const LEVEL_STEP = 0.5
/** The Web Mercator square ends here. A pole has no point on it. */
const MAX_LATITUDE = 85.0511287798066

/** Neighbors on one circle are exactly the join distance apart, give or take rounding. */
const ROUNDING_PT = 1e-6

/** A point on the map, as a fraction of the world's width, with `y` down. */
export type MapPoint = { x: number; y: number }
type MapPlace = MapPoint & { place: PinInput }
/** Places with a pin each, on a circle around the first one's point. */
type PinCircle = {
  places: MapPlace[]
  radiusPt: number
  offsets: PinGroup['offset'][]
  pins: MapPoint[]
}

/** Where a coordinate is on the map. */
export function mapPoint(latitude: number, longitude: number): MapPoint {
  const lat = clamp(latitude, -MAX_LATITUDE, MAX_LATITUDE)
  const radians = (lat * Math.PI) / 180
  return {
    x: (longitude + 180) / 360,
    y: 0.5 - Math.asinh(Math.tan(radians)) / (2 * Math.PI),
  }
}

const onMap = (place: PinInput): MapPlace => ({ place, ...mapPoint(place.lat, place.lon) })

/** How wide the whole world is at a zoom level, in points. */
export const worldWidthAt = (level: number): number => WORLD_WIDTH_AT_LEVEL_0_PT * 2 ** level

/** The distance between two points as a fraction of the world's width, the short way around. */
function mapDistance(a: MapPoint, b: MapPoint): number {
  const across = Math.abs(a.x - b.x)
  return Math.hypot(Math.min(across, 1 - across), a.y - b.y)
}

/**
 * The zoom level of a map whose whole world is `worldWidthPt` wide, for `groupPins`. It rounds
 * down, so places count as closer than they are and drawn pins never touch.
 */
export function pinLevel(worldWidthPt: number): number {
  const level = Math.log2(worldWidthPt / WORLD_WIDTH_AT_LEVEL_0_PT)
  return clamp(Math.floor(level / LEVEL_STEP) * LEVEL_STEP, 0, CLOSEST_LEVEL)
}

// Largest first, then by key, so every client gives the same pins.
const byCount = (a: PinInput, b: PinInput) =>
  b.count - a.count || (a.key < b.key ? -1 : a.key > b.key ? 1 : 0)

/**
 * Join places too near each other to tap apart into one pin. At the closest level each place has
 * its own pin, and places too near each other go on a circle. The result depends on the level
 * only, so moving the map never changes the pins.
 */
export function groupPins(places: readonly PinInput[], level: number): PinGroup[] {
  const worldWidthPt = worldWidthAt(level)
  const joinDistance = PIN_JOIN_PT / worldWidthPt
  const groups: [MapPlace, ...MapPlace[]][] = []
  for (const place of places.toSorted(byCount).map(onMap)) {
    let nearest: MapPlace[] | undefined
    let nearestDistance = joinDistance
    for (const group of groups) {
      const distance = mapDistance(group[0], place)
      if (distance < nearestDistance) {
        nearest = group
        nearestDistance = distance
      }
    }
    if (nearest) nearest.push(place)
    else groups.push([place])
  }
  if (level >= CLOSEST_LEVEL) return pinsApart(groups, worldWidthPt)
  return groups.map((group) => ({
    members: group.map(({ place }) => place.key),
    lat: group[0].place.lat,
    lon: group[0].place.lon,
    count: group.reduce((total, { place }) => total + place.count, 0),
    offset: { x: 0, y: 0 },
  }))
}

/** One pin for each place. Groups whose pins would cover each other share one circle. */
function pinsApart(groups: MapPlace[][], worldWidthPt: number): PinGroup[] {
  const circles = groups.map((group) => pinCircle(group, worldWidthPt))
  let index = 0
  while (index < circles.length) {
    const circle = circles[index]!
    const other = circles.findIndex(
      (candidate, at) => at !== index && pinsTouch(candidate, circle, worldWidthPt),
    )
    if (other < 0) {
      index += 1
      continue
    }
    // The larger circle can reach a group already checked, so go on from the merged one.
    const [kept, merged] = other < index ? [other, index] : [index, other]
    const places = [...circles[kept]!.places, ...circles[merged]!.places]
    circles[kept] = pinCircle(
      places.sort((a, b) => byCount(a.place, b.place)),
      worldWidthPt,
    )
    circles.splice(merged, 1)
    index = kept
  }
  return circles.flatMap(({ places, offsets }) => {
    const { lat, lon } = places[0]!.place
    return places.map(({ place }, at) => ({
      members: [place.key],
      lat,
      lon,
      count: place.count,
      offset: offsets[at]!,
    }))
  })
}

/** Lay places out evenly from the top, clockwise, on the smallest circle that keeps them apart. */
function pinCircle(places: MapPlace[], worldWidthPt: number): PinCircle {
  const center = places[0]!
  const radiusPt = places.length === 1 ? 0 : PIN_JOIN_PT / (2 * Math.sin(Math.PI / places.length))
  const offsets = places.map((_, index) => {
    const angle = (2 * Math.PI * index) / places.length
    return { x: radiusPt * Math.sin(angle), y: -radiusPt * Math.cos(angle) }
  })
  const pins = offsets.map(({ x, y }) => ({
    x: center.x + x / worldWidthPt,
    y: center.y + y / worldWidthPt,
  }))
  return { places, radiusPt, offsets, pins }
}

function pinsTouch(a: PinCircle, b: PinCircle, worldWidthPt: number): boolean {
  const tooClosePt = PIN_JOIN_PT - ROUNDING_PT
  const centersPt = mapDistance(a.places[0]!, b.places[0]!) * worldWidthPt
  // Most circles are too far apart for any pins to touch, which saves comparing every pin.
  if (centersPt >= a.radiusPt + b.radiusPt + PIN_JOIN_PT) return false
  return a.pins.some((pin) =>
    b.pins.some((other) => mapDistance(pin, other) * worldWidthPt < tooClosePt),
  )
}

/** The lowest level that shows a group's places as more than one pin, to zoom to on a tap. */
export function splitLevel(members: readonly PinInput[]): number {
  for (let level = 0; level < CLOSEST_LEVEL; level += LEVEL_STEP) {
    if (groupPins(members, level).length > 1) return level
  }
  return CLOSEST_LEVEL
}
