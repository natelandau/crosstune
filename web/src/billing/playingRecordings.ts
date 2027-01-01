import { captureDatabaseFailure } from '../db/captureDatabaseFailure'
import type { CrosstuneDb } from '../db/schema'
import type { LocalRecording } from '../db/types'
import { compareCreation } from '../sync/timestamps'

const COUNTED_FIELDS = [
  'id',
  'created_at',
  'server_seq',
  'deleted_at',
  'state',
  'playback_bytes',
  'split_from_id',
] as const

export type CountedRecording = Pick<LocalRecording, (typeof COUNTED_FIELDS)[number]>

/** Whether two reads, each in the same order, give every plan the same answer. */
export function areSameCountedRecordings(
  a: readonly CountedRecording[],
  b: readonly CountedRecording[],
): boolean {
  return (
    a.length === b.length &&
    a.every((row, i) => COUNTED_FIELDS.every((field) => row[field] === b[i]![field]))
  )
}

/** Which of an account's recordings play on its plan, and how many more it can hold. */
export interface PlayingRecordings {
  /** A recording the rows do not hold, such as one saved since they were read, plays while there
   * is room, so it is not gated before they catch up. */
  plays: (id: string) => boolean
  /** Whether the plan is why a recording does not play. Ask it before a lock or a Plan overlay: a
   * deleted recording does not play either, and no plan would play it. */
  holdsBack: (id: string) => boolean
  /** How many recordings count toward the limit, whether or not there is one. */
  counted: number
  /** How many recordings play, or null when all do. */
  limit: number | null
  /** How many more recordings fit, or null with no limit. */
  room: number | null
  /** The recording in the limit's last place, or null while there is room or with no limit. */
  lastPlaceId: string | null
}

/** A failed recording with no audio has nothing to lock, so it plays but takes no place. */
export function isFailedWithoutAudio(recording: CountedRecording): boolean {
  return recording.state === 'failed' && recording.playback_bytes == null
}

/** Whether a recording is deleted, or is a split piece the server has not accepted, which waits
 * and under a limit neither plays nor takes a place. */
function isDeletedOrUnacceptedPiece(recording: CountedRecording): boolean {
  return !!recording.deleted_at || (recording.split_from_id != null && !(recording.server_seq > 0))
}

/** Whether a recording takes one of a free plan's places. A failed recording with no audio does
 * not, nor does a split piece the server has not accepted. */
export function countsTowardLimit(recording: CountedRecording): boolean {
  return !isDeletedOrUnacceptedPiece(recording) && !isFailedWithoutAudio(recording)
}

/** Accepted recordings first, then by creation, so every device plays the same ones. */
function comparePlaces(a: CountedRecording, b: CountedRecording): number {
  return Number(b.server_seq > 0) - Number(a.server_seq > 0) || compareCreation(a, b)
}

/** Judge an account's recordings against its plan's limit, null for a plan with none. */
export function playingRecordings(
  rows: readonly CountedRecording[],
  limit: number | null,
): PlayingRecordings {
  const counting = rows.filter(countsTowardLimit)
  const counted = counting.length
  const deletedIds = new Set(rows.filter((row) => row.deleted_at).map((row) => row.id))
  if (limit === null) {
    const plays = (id: string) => !deletedIds.has(id)
    return { plays, holdsBack: () => false, counted, limit, room: null, lastPlaceId: null }
  }
  const placed = counting.sort(comparePlaces).slice(0, limit)
  const playingIds = new Set(
    [
      ...placed,
      ...rows.filter((row) => !isDeletedOrUnacceptedPiece(row) && isFailedWithoutAudio(row)),
    ].map((row) => row.id),
  )
  const readIds = new Set(rows.map((row) => row.id))
  const room = Math.max(0, limit - counted)
  const plays = (id: string) => playingIds.has(id) || (room !== 0 && !readIds.has(id))
  return {
    plays,
    holdsBack: (id) => !plays(id) && !deletedIds.has(id),
    counted,
    limit,
    room,
    lastPlaceId: placed[limit - 1]?.id ?? null,
  }
}

/**
 * Judge the account's recordings against `limit` as stored now, for a save that the shared live
 * read may not hold yet. Null when the read failed, which is reported and never stops a save.
 */
export async function readPlayingRecordings(
  db: CrosstuneDb,
  limit: number,
): Promise<PlayingRecordings | null> {
  try {
    return playingRecordings(await db.recordings.toArray(), limit)
  } catch (error) {
    captureDatabaseFailure(error)
    return null
  }
}

/**
 * How many held recordings a push can send: the places in `limit` that the server's recordings
 * leave open. Unlike `PlayingRecordings.room`, the held recordings themselves use none. Call inside
 * the transaction that reads the batch it bounds.
 */
export async function readSendingRoom(db: CrosstuneDb, limit: number): Promise<number> {
  const stored = await db.recordings
    .filter((row) => row.server_seq > 0 && countsTowardLimit(row))
    .count()
  return Math.max(0, limit - stored)
}
