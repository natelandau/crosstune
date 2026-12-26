import { foldText } from '../text/fold'
import { compareText, groupByFold, heldSpelling } from '../text/spelling'
import { isPrecise, metersFrom } from './placeDistances'

/** The fields of a recording that say where it was made. A full local row satisfies it. */
export interface PlacedRecording {
  id: string
  place_id?: string | null
  place_name?: string | null
  place_lat?: number | null
  place_lon?: number | null
  /** Absent or null for a point set by hand or read from a file. */
  place_accuracy_m?: number | null
}

/** A saved location, deleted or not. A full local row satisfies it. */
export interface SavedPlaceRow {
  id: string
  name: string
  address?: string | null
  lat?: number | null
  lon?: number | null
  deleted_at?: string | null
}

/** The recordings made at one place, at the mean of their coordinates. */
export interface PlaceOfRecordings {
  /**
   * `id:<place_id>`, `name:<folded name>`, or `at:<lat>,<lon>` in thousandths of a degree. One
   * name at points far apart adds `@<lat>,<lon>`.
   */
  key: string
  /** Null for a place known only by its coordinates. */
  name: string | null
  /** Null for a place that is not a saved location. */
  address: string | null
  lat: number
  lon: number
  /** Whether nothing says exactly where the place is: no saved location and no precise point. */
  isApproximate: boolean
  /** In the order the recordings were given. */
  recordingIds: string[]
}

/** The farthest a recording can be from the first one of its name and share its place. */
const SAME_NAME_RADIUS_M = 50_000

interface Coordinates {
  lat: number
  lon: number
}

interface PlaceMembers {
  key: string
  saved: SavedPlaceRow | undefined
  recordings: PlacedRecording[]
}

function coordinatesOf(
  lat: number | null | undefined,
  lon: number | null | undefined,
): Coordinates | null {
  return typeof lat === 'number' && typeof lon === 'number' ? { lat, lon } : null
}

const pointOf = (recording: PlacedRecording) =>
  coordinatesOf(recording.place_lat, recording.place_lon)

/** Thousandths of a degree, rounded half away from zero as Swift's `.rounded()` does. */
function milli(degrees: number): number {
  return Math.sign(degrees) * Math.round(Math.abs(degrees) * 1000)
}

const milliKey = ({ lat, lon }: Coordinates) => `${milli(lat)},${milli(lon)}`

/**
 * The saved place when it is live, else the place name, else the coordinates. A missing or
 * deleted saved place falls through to the next key. Null for a recording with no place.
 */
function placeKey(recording: PlacedRecording, saved: SavedPlaceRow | undefined): string | null {
  if (saved) return `id:${saved.id}`
  const name = heldSpelling(recording.place_name)
  if (name !== null) return `name:${foldText(name)}`
  const at = pointOf(recording)
  return at ? `at:${milliKey(at)}` : null
}

/**
 * One group for each part of the world that holds the name, since two places far apart can share
 * one. Reading the recordings by ID gives every device the same parts and keys.
 */
function splitFarApart(group: PlaceMembers): PlaceMembers[] {
  const parts: { first: Coordinates; ids: Set<string> }[] = []
  for (const recording of group.recordings.toSorted((a, b) => compareText(a.id, b.id))) {
    const at = pointOf(recording)
    if (!at) continue
    const part = parts.find(({ first }) => metersFrom(first, at) <= SAME_NAME_RADIUS_M)
    if (part) part.ids.add(recording.id)
    else parts.push({ first: at, ids: new Set([recording.id]) })
  }
  if (parts.length < 2) return [group]
  return parts.map(({ first, ids }, index) => ({
    key: `${group.key}@${milliKey(first)}`,
    saved: undefined,
    recordings: group.recordings.filter(
      (recording) => ids.has(recording.id) || (index === 0 && !pointOf(recording)),
    ),
  }))
}

/** The spelling most recordings use, ties to the first in UTF-16 code unit order. */
function mostCommonName(recordings: readonly PlacedRecording[]): string | null {
  const groups = groupByFold(recordings, (recording) => recording.place_name).sort(
    (a, b) => b.members.length - a.members.length || compareText(a.shown, b.shown),
  )
  return groups[0]?.shown ?? null
}

/** The mean of the recordings' coordinates, summed in input order, else the saved place's. */
function centerOf({ saved, recordings }: PlaceMembers): Coordinates | null {
  const located = recordings.flatMap((recording) => pointOf(recording) ?? [])
  if (located.length === 0) return saved ? coordinatesOf(saved.lat, saved.lon) : null
  let lat = 0
  let lon = 0
  for (const point of located) {
    lat += point.lat
    lon += point.lon
  }
  return { lat: lat / located.length, lon: lon / located.length }
}

const hasPrecisePoint = (recording: PlacedRecording) =>
  pointOf(recording) !== null && isPrecise(recording.place_accuracy_m ?? null)

function byName(a: string | null, b: string | null): number {
  if (a === null || b === null) return a === b ? 0 : a === null ? 1 : -1
  return compareText(a, b)
}

/**
 * The places the given live recordings were made at, one per saved place, place name, or rounded
 * coordinates, so every screen that shows places agrees on them. The place with the most
 * recordings is first. A place with no coordinates at all is left off.
 */
export function placesOfRecordings(
  recordings: readonly PlacedRecording[],
  saved: readonly SavedPlaceRow[],
): PlaceOfRecordings[] {
  const savedById = new Map(saved.filter((place) => !place.deleted_at).map((p) => [p.id, p]))
  const groups = new Map<string, PlaceMembers>()
  for (const recording of recordings) {
    const place = recording.place_id ? savedById.get(recording.place_id) : undefined
    const key = placeKey(recording, place)
    if (key === null) continue
    const group = groups.get(key)
    if (group) group.recordings.push(recording)
    else groups.set(key, { key, saved: place, recordings: [recording] })
  }
  const result: PlaceOfRecordings[] = []
  for (const group of [...groups.values()].flatMap((g) =>
    g.key.startsWith('name:') ? splitFarApart(g) : [g],
  )) {
    const center = centerOf(group)
    if (!center) continue
    result.push({
      key: group.key,
      name: heldSpelling(group.saved?.name) ?? mostCommonName(group.recordings),
      address: group.saved?.address ?? null,
      lat: center.lat,
      lon: center.lon,
      isApproximate: !group.saved && !group.recordings.some(hasPrecisePoint),
      recordingIds: group.recordings.map(({ id }) => id),
    })
  }
  return result.sort(
    (a, b) =>
      b.recordingIds.length - a.recordingIds.length ||
      byName(a.name, b.name) ||
      compareText(a.key, b.key),
  )
}
