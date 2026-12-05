import { foldText } from '../../text/fold'
import { compareText, groupByFold, heldSpelling } from '../../text/spelling'
import type { RecordingPlace, StatsPlace, StatsRecording } from './types'

interface Coordinates {
  lat: number
  lon: number
}

interface PlaceMembers {
  saved: StatsPlace | undefined
  recordings: StatsRecording[]
}

function coordinatesOf(
  lat: number | null | undefined,
  lon: number | null | undefined,
): Coordinates | null {
  return typeof lat === 'number' && typeof lon === 'number' ? { lat, lon } : null
}

/** Thousandths of a degree, rounded half away from zero as Swift's `.rounded()` does. */
function milli(degrees: number): number {
  return Math.sign(degrees) * Math.round(Math.abs(degrees) * 1000)
}

/**
 * The saved place when it is live, else the place name, else the coordinates. A missing or
 * deleted saved place falls through to the next key. Null for a recording with no place.
 */
function placeKey(recording: StatsRecording, saved: StatsPlace | undefined): string | null {
  if (saved) return `id:${saved.id}`
  const name = heldSpelling(recording.place_name)
  if (name !== null) return `name:${foldText(name)}`
  const at = coordinatesOf(recording.place_lat, recording.place_lon)
  return at ? `at:${milli(at.lat)},${milli(at.lon)}` : null
}

/** The spelling most recordings use, ties to the first in UTF-16 code unit order. */
function mostCommonName(recordings: readonly StatsRecording[]): string | null {
  const groups = groupByFold(recordings, (recording) => recording.place_name).sort(
    (a, b) => b.members.length - a.members.length || compareText(a.shown, b.shown),
  )
  return groups[0]?.shown ?? null
}

/** The mean of the recordings' coordinates, summed in input order, else the saved place's. */
function pinOf({ saved, recordings }: PlaceMembers): Coordinates | null {
  const located = recordings.flatMap(
    (recording) => coordinatesOf(recording.place_lat, recording.place_lon) ?? [],
  )
  if (located.length === 0) return saved ? coordinatesOf(saved.lat, saved.lon) : null
  let lat = 0
  let lon = 0
  for (const point of located) {
    lat += point.lat
    lon += point.lon
  }
  return { lat: lat / located.length, lon: lon / located.length }
}

function byName(a: string | null, b: string | null): number {
  if (a === null || b === null) return a === b ? 0 : a === null ? 1 : -1
  return compareText(a, b)
}

/**
 * The places of the given recordings, one per saved place, place name, or rounded coordinates,
 * for the Places map. A place with no coordinates at all is left off.
 */
export function groupPlaces(
  recordings: readonly StatsRecording[],
  places: readonly StatsPlace[],
): RecordingPlace[] {
  const savedById = new Map(places.filter((place) => !place.deleted_at).map((p) => [p.id, p]))
  const groups = new Map<string, PlaceMembers>()
  for (const recording of recordings) {
    const saved = recording.place_id ? savedById.get(recording.place_id) : undefined
    const key = placeKey(recording, saved)
    if (key === null) continue
    const group = groups.get(key)
    if (group) group.recordings.push(recording)
    else groups.set(key, { saved, recordings: [recording] })
  }
  const result: RecordingPlace[] = []
  for (const [key, group] of groups) {
    const pin = pinOf(group)
    if (!pin) continue
    result.push({
      key,
      name: heldSpelling(group.saved?.name) ?? mostCommonName(group.recordings),
      lat: pin.lat,
      lon: pin.lon,
      count: group.recordings.length,
    })
  }
  return result.sort(
    (a, b) => b.count - a.count || byName(a.name, b.name) || compareText(a.key, b.key),
  )
}
