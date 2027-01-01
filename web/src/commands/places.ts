import { PLACE_LIMITS } from '../api/vocabulary'
import type { CrosstuneDb } from '../db/schema'
import type { LocalPlace, LocalRecording } from '../db/types'
import { byDistance, isPrecise, MATCH_RADIUS_M, metersFrom } from '../domain/placeDistances'
import { PLACE_NAME_REQUIRED, PLACE_NOT_FOUND, RECORDING_NOT_FOUND, RowGoneError } from './messages'
import { requeueFailedUpload, updateRecording, type RecordingPlace } from './recordings'
import { deleteCascading } from './cascade'
import { newId, now, putRow, recordingTx, writeTx } from './write'

/** How a recording's place is chosen. */
export type PlacePick =
  /** A search result: replaces the coordinates and links the saved place made from it, if any. */
  | {
      kind: 'search'
      place: RecordingPlace & { name: string }
      savedPlaceId?: string
    }
  /**
   * A saved place near the recording or picked from the list: the recording keeps its own
   * coordinates.
   */
  | { kind: 'nearby' | 'saved'; place: LocalPlace }

/** `text` trimmed and cut to `limit` code points, as the server counts them; null when empty. */
function cleaned(text: string | null | undefined, limit: number): string | null {
  const trimmed = text?.trim()
  return trimmed ? [...trimmed].slice(0, limit).join('') : null
}

/** The live saved place; call inside writeTx. */
async function livePlace(db: CrosstuneDb, id: string): Promise<LocalPlace> {
  const place = await db.places.get(id)
  if (!place || place.deleted_at) throw new RowGoneError(PLACE_NOT_FOUND)
  return place
}

export async function createSavedPlace(
  db: CrosstuneDb,
  fields: {
    name: string
    lat: number
    lon: number
    address?: string | null
    applePlaceId?: string | null
  },
): Promise<LocalPlace> {
  const name = cleaned(fields.name, PLACE_LIMITS.name)
  if (!name) throw new Error(PLACE_NAME_REQUIRED)
  const at = now()
  const place: LocalPlace = {
    id: newId(),
    created_at: at,
    updated_at: at,
    deleted_at: null,
    server_seq: 0,
    name,
    lat: fields.lat,
    lon: fields.lon,
    address: cleaned(fields.address, PLACE_LIMITS.address),
    apple_place_id: cleaned(fields.applePlaceId, PLACE_LIMITS.apple_place_id),
  }
  await writeTx(db, async () => {
    await putRow(db, 'places', place)
  })
  return (await db.places.get(place.id)) ?? place
}

/** A saved place's name as a rename stores it, to tell a rename from the name it already has. */
export function savedPlaceName(name: string): string | null {
  return cleaned(name, PLACE_LIMITS.name)
}

export async function renameSavedPlace(db: CrosstuneDb, id: string, name: string): Promise<void> {
  const cleanName = savedPlaceName(name)
  if (!cleanName) throw new Error(PLACE_NAME_REQUIRED)
  await writeTx(db, async () => {
    const place = await livePlace(db, id)
    await putRow(db, 'places', { ...place, name: cleanName, updated_at: now() })
  })
}

/** Recordings keep their link, which the server clears; each shows its own name meanwhile. */
export async function deleteSavedPlace(db: CrosstuneDb, id: string): Promise<void> {
  await writeTx(db, async () => {
    await livePlace(db, id)
    await deleteCascading(db, 'places', id, now())
  })
}

/** Whether the recording's point is only a copy of the saved place's, so it says nothing of its own. */
const borrowsPoint = (recording: LocalRecording, place: LocalPlace) =>
  recording.place_origin === 'picked' &&
  recording.place_accuracy_m == null &&
  recording.place_lat === place.lat &&
  recording.place_lon === place.lon

/**
 * Links every live recording of one saved place to another, all or none, and with `deleteSource`
 * deletes the emptied place in the same write. A recording keeps its own point; one that took the
 * old place's point takes the new one's, unnamed so the server names it.
 */
export async function moveSavedPlaceRecordings(
  db: CrosstuneDb,
  fromId: string,
  toId: string,
  { deleteSource }: { deleteSource: boolean },
): Promise<void> {
  if (fromId === toId) throw new Error(`Expected two different saved places, got ${fromId} twice`)
  await recordingTx(db, async () => {
    const from = await livePlace(db, fromId)
    const to = await livePlace(db, toId)
    const linked = await db.recordings
      .filter((row) => row.place_id === fromId && !row.deleted_at)
      .toArray()
    for (const row of linked) {
      await putRow(db, 'recordings', {
        ...row,
        ...(borrowsPoint(row, from) && { place_lat: to.lat, place_lon: to.lon, place_name: null }),
        place_id: to.id,
        updated_at: now(),
      })
      await requeueFailedUpload(db, row.id)
    }
    if (deleteSource) await deleteSavedPlace(db, fromId)
  })
}

/**
 * Sets a live recording's place from a pick and records that the musician chose it. A saved
 * place picked for a recording with no coordinates lends its own point; otherwise the recording
 * keeps its coordinates, accuracy, and own name.
 */
export async function setRecordingPlace(
  db: CrosstuneDb,
  recordingId: string,
  pick: PlacePick,
): Promise<void> {
  await placeRecording(db, recordingId, async () =>
    pick.kind === 'search'
      ? {
          kind: 'search',
          place: pick.place,
          saved: pick.savedPlaceId ? await livePlace(db, pick.savedPlaceId) : null,
        }
      : { kind: 'saved', place: await livePlace(db, pick.place.id) },
  )
}

/** A pick whose saved place has been read live in the transaction that writes it. */
type ReadPick =
  | { kind: 'search'; place: RecordingPlace & { name: string }; saved: LocalPlace | null }
  | { kind: 'saved'; place: LocalPlace }

/** `setRecordingPlace` for a pick `read` reads once the recording is known to be live. */
async function placeRecording(
  db: CrosstuneDb,
  recordingId: string,
  read: () => Promise<ReadPick>,
): Promise<void> {
  await recordingTx(db, async () => {
    const row = await db.recordings.get(recordingId)
    if (!row || row.deleted_at) throw new RowGoneError(RECORDING_NOT_FOUND)
    const pick = await read()
    const next = { ...row, place_origin: 'picked', updated_at: now() }
    if (pick.kind === 'search') {
      // A dropped pin the server could not name yet is left unnamed for its place job.
      next.place_name = pick.place.name.trim() || null
      next.place_lat = pick.place.lat
      next.place_lon = pick.place.lon
      next.place_accuracy_m = null
      next.place_id = pick.saved?.id ?? null
    } else {
      if (row.place_lat == null || row.place_lon == null) {
        next.place_lat = pick.place.lat
        next.place_lon = pick.place.lon
        next.place_accuracy_m = null
      }
      next.place_id = pick.place.id
    }
    await putRow(db, 'recordings', next)
    await requeueFailedUpload(db, recordingId)
  })
}

/**
 * The one live saved place within 30 m of a precise fix, the one the server's place job would
 * link, or undefined. A loose fix, or two places in range, links none, since the fix could be at
 * any of them.
 */
export function savedPlaceAt(
  places: readonly LocalPlace[],
  at: RecordingPlace,
): LocalPlace | undefined {
  if (!isPrecise(at.accuracyM)) return undefined
  const live = places.filter((place) => !place.deleted_at)
  const near = byDistance(at, live, MATCH_RADIUS_M)
  return near.length === 1 ? near[0]?.place : undefined
}

/**
 * Moves a live recording to the device's fix, as a capture records it: its accuracy kept, its
 * name cleared for the server to name, and linked to the saved place the fix is at, if any.
 */
export async function setCurrentPlace(
  db: CrosstuneDb,
  recordingId: string,
  place: RecordingPlace,
): Promise<void> {
  await recordingTx(db, async () => {
    const row = await db.recordings.get(recordingId)
    if (!row || row.deleted_at) throw new RowGoneError(RECORDING_NOT_FOUND)
    const saved = savedPlaceAt(await db.places.toArray(), place)
    await putRow(db, 'recordings', {
      ...row,
      place_name: null,
      place_lat: place.lat,
      place_lon: place.lon,
      place_accuracy_m: place.accuracyM,
      place_origin: 'device',
      place_id: saved?.id ?? null,
      updated_at: now(),
    })
    await requeueFailedUpload(db, recordingId)
  })
}

/** A place picked by hand that a recording moves to: its name and point, with no accuracy. */
export type PickedPoint = { name: string; lat: number; lon: number }

/** A saved place a pick makes once the edit is saved. */
export type SavedPlaceDraft = {
  name: string
  address: string | null
  lat: number
  lon: number
  applePlaceId: string | null
}

/**
 * A pick that links a saved place, made first when the pick makes one. A link or a new place
 * `over` a point picked before it moves the recording there; with none the recording keeps its own.
 */
export type PlaceLink =
  /** A search result, with the saved place it makes when it is a venue or a street address. */
  | { kind: 'search'; place: PickedPoint; saving: SavedPlaceDraft | null }
  | { kind: 'link'; method: 'nearby' | 'saved'; placeId: string; over: PickedPoint | null }
  | { kind: 'create'; method: 'nearby' | 'saved'; draft: SavedPlaceDraft; over: PickedPoint | null }

/** A name as the duplicate rule compares it: trimmed, in one case. */
const nameKey = (name: string) => name.trim().toLowerCase()

/**
 * The live saved place a pick refers to, so a repeat pick links rather than saves twice: the one
 * with its Apple Maps id, else one of its name, trimmed and in any case, within 30 m. The name
 * match also covers an id, since a place saved from a search with no id has none.
 */
export function savedPlaceFor(
  places: readonly LocalPlace[],
  draft: { name: string; lat: number; lon: number; applePlaceId: string | null },
): LocalPlace | undefined {
  const live = places.filter((place) => !place.deleted_at)
  const appleId = cleaned(draft.applePlaceId, PLACE_LIMITS.apple_place_id)
  const byId = appleId ? live.find((place) => place.apple_place_id === appleId) : undefined
  const name = nameKey(draft.name)
  return (
    byId ??
    live.find((place) => nameKey(place.name) === name && metersFrom(place, draft) <= MATCH_RADIUS_M)
  )
}

const asSearch = (point: PickedPoint) => ({ ...point, accuracyM: null })

/**
 * Writes a pick that links a saved place, making the place first when the pick does, all in one
 * transaction. True when it made one. A draft whose place is saved already, by `savedPlaceFor`,
 * links that one, checked here since the saved places may have changed since the pick.
 */
export async function linkRecordingPlace(
  db: CrosstuneDb,
  recordingId: string,
  link: PlaceLink,
): Promise<boolean> {
  return recordingTx(db, async () => {
    const linked = (read: () => Promise<LocalPlace>, over: PickedPoint | null) =>
      placeRecording(db, recordingId, async () => {
        const place = await read()
        return over
          ? { kind: 'search', place: asSearch(over), saved: place }
          : { kind: 'saved', place }
      })
    const saved = async (draft: SavedPlaceDraft) => savedPlaceFor(await db.places.toArray(), draft)
    const create = (draft: SavedPlaceDraft) => createSavedPlace(db, draft)
    switch (link.kind) {
      case 'search': {
        const existing = link.saving && (await saved(link.saving))
        const made = !existing && link.saving ? await create(link.saving) : null
        await placeRecording(db, recordingId, async () => ({
          kind: 'search',
          place: asSearch(link.place),
          saved: existing || made,
        }))
        return made !== null
      }
      case 'link':
        await linked(() => livePlace(db, link.placeId), link.over)
        return false
      case 'create': {
        const existing = await saved(link.draft)
        const place = existing ?? (await create(link.draft))
        await linked(async () => place, link.over)
        return !existing
      }
    }
  })
}

/**
 * Saves an edit's fields and, when given, the pick that links a saved place, in one
 * transaction, so neither lands without the other. True when the pick made a saved place.
 */
export async function editRecording(
  db: CrosstuneDb,
  recordingId: string,
  patch: Parameters<typeof updateRecording>[2],
  link: PlaceLink | null,
): Promise<boolean> {
  return recordingTx(db, async () => {
    await updateRecording(db, recordingId, patch)
    return link ? linkRecordingPlace(db, recordingId, link) : false
  })
}
