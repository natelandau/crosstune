import * as Sentry from '@sentry/react'
import Dexie from 'dexie'
import { CASCADING_TABLES, MAX_CASCADED_ROWS } from '../api/vocabulary'
import { readSendingRoom } from '../billing/playingRecordings'
import { compareCreation } from '../sync/timestamps'
import { getLocalOnlyRows } from './meta'
import type { CrosstuneDb } from './schema'
import {
  AI_ANSWERS,
  type AIPermission,
  isEventTable,
  isFileTable,
  rowKey,
  type LocalRecording,
  type OutboxEntry,
  type RowRef,
  type TableName,
} from './types'

export const PUSH_BATCH_SIZE = 500

/**
 * Queue a change. A row has at most one entry: the newest write carries the whole row, and
 * keeps every `cascaded` ref the entry it replaces carried, since those rows stay deleted
 * locally whatever the new change is.
 */
export async function enqueue(db: CrosstuneDb, entry: Omit<OutboxEntry, 'seq'>): Promise<void> {
  // The read and write must share a transaction: otherwise two concurrent enqueues for the
  // same row can both see no existing entry and collide on the unique [table+row_id] index.
  await db.transaction('rw', db.outbox, async () => {
    await queueOver(db, entry, await pendingFor(db, entry.table, entry.row_id))
  })
}

/** Add refs to `pending`'s `cascaded`, as an `enqueue` of the same change naming them does.
 * Call with the row's queued change, read in the caller's transaction. */
export async function addCascaded(
  db: CrosstuneDb,
  pending: OutboxEntry,
  cascaded: readonly RowRef[],
): Promise<void> {
  const { table, row_id, op, updated_at, data } = pending
  await db.transaction('rw', db.outbox, async () => {
    await queueOver(db, { table, row_id, op, updated_at, data, cascaded: [...cascaded] }, pending)
  })
}

/** Write `entry` as the row's one queued change, in place of `existing` when there is one. */
async function queueOver(
  db: CrosstuneDb,
  entry: Omit<OutboxEntry, 'seq'>,
  existing: OutboxEntry | undefined,
): Promise<void> {
  const { cascaded: added = [], ...change } = withGivenAnswers(entry, existing)
  const cascaded = mergeCascaded(entry, existing?.cascaded ?? [], added)
  // A cascading table's delete always carries `cascaded`, even an empty list, since the server
  // reads a list as every row the device deleted and a missing one as a client that names none.
  const namesRows =
    cascaded.length > 0 ||
    (entry.op === 'delete' && (CASCADING_TABLES as readonly string[]).includes(entry.table))
  const queued = namesRows ? { ...change, cascaded } : change
  if (existing?.seq !== undefined) {
    await db.outbox.put({ ...queued, seq: existing.seq })
  } else {
    await db.outbox.add(queued)
  }
}

/**
 * Leave every AI answer out of a settings change, but the ones that this write or the change it
 * replaces gave.
 */
function withGivenAnswers(
  entry: Omit<OutboxEntry, 'seq'>,
  existing: OutboxEntry | undefined,
): Omit<OutboxEntry, 'seq'> {
  if (entry.table !== 'user_settings' || !entry.data) return entry
  const answered = { ...existing?.answered_at, ...entry.answered_at }
  const data = { ...entry.data }
  for (const answer of AI_ANSWERS) if (!answered[answer]) delete data[answer]
  return { ...entry, data, answered_at: answered }
}

/**
 * Take AI answers out of a queued settings change, so no push sends them. Call with the row's
 * queued change, read in the caller's transaction.
 */
export async function dropAnswers(
  db: CrosstuneDb,
  pending: OutboxEntry,
  dropped: readonly AIPermission[],
): Promise<void> {
  const data = { ...pending.data }
  const answered = { ...pending.answered_at }
  for (const answer of dropped) {
    delete data[answer]
    delete answered[answer]
  }
  await db.outbox.put({ ...pending, data, answered_at: answered })
}

/** The refs of both lists without duplicates, earlier ones first, cut to `MAX_CASCADED_ROWS`,
 * since the API refuses a whole push that holds a change over it. Reports the first cut of an
 * entry only, once the write commits: an entry already at the cap was reported. Call inside a
 * transaction. */
function mergeCascaded(
  { table, row_id: id }: Pick<OutboxEntry, 'table' | 'row_id'>,
  earlier: readonly RowRef[],
  later: readonly RowRef[],
): RowRef[] {
  const byKey = new Map<string, RowRef>()
  for (const ref of [...earlier, ...later]) byKey.set(rowKey(ref.table, ref.id), ref)
  const merged = [...byKey.values()]
  if (merged.length <= MAX_CASCADED_ROWS) return merged
  // A cut ref is a row this device may keep deleted while the server holds it live.
  if (earlier.length < MAX_CASCADED_ROWS) {
    const report = () =>
      Sentry.captureMessage('sync: cascaded rows cut', {
        level: 'warning',
        extra: { table, id, count: merged.length },
      })
    // Only a committed cut is reported: a rolled-back write would report a change that never
    // landed, and its retry would report the same row again. An outer transaction shares this
    // IndexedDB transaction, so its commit is the one that counts.
    Dexie.currentTransaction.idbtrans.addEventListener('complete', report, { once: true })
  }
  return merged.slice(0, MAX_CASCADED_ROWS)
}

/** The row's queued change, if any; a file transfer waits while its row still has one. */
export function pendingFor(
  db: CrosstuneDb,
  table: TableName,
  rowId: string,
): Promise<OutboxEntry | undefined> {
  return db.outbox.where('[table+row_id]').equals([table, rowId]).first()
}

/**
 * The queued changes keyed by row, all of them or only those of `tables`. Call inside the
 * transaction that acts on them.
 */
export async function pendingByRow(
  db: CrosstuneDb,
  tables?: readonly TableName[],
): Promise<Map<string, OutboxEntry>> {
  const entries =
    tables === undefined
      ? await db.outbox.toArray()
      : (
          await Promise.all(
            tables.map((table) =>
              db.outbox
                .where('[table+row_id]')
                .between([table, Dexie.minKey], [table, Dexie.maxKey])
                .toArray(),
            ),
          )
        ).flat()
  return new Map(entries.map((entry) => [rowKey(entry.table, entry.row_id), entry]))
}

/** The tables whose rows name a recording in `recording_id`, which the server refuses while it
 * does not have that recording. */
const RECORDING_DEPENDENTS: readonly TableName[] = [
  'recording_loops',
  'play_events',
  'practice_sessions',
]

/** The recording a queued upsert of a recording-dependent row names, if any. */
export function dependentRecordingId(entry: OutboxEntry): string | null {
  if (entry.op === 'delete' || !RECORDING_DEPENDENTS.includes(entry.table)) return null
  const id = entry.data?.recording_id
  return typeof id === 'string' ? id : null
}

/**
 * The recordings among `heldIds` that a push leaves unsent: on a free plan, all but the oldest that
 * fit beside the server's recordings, and none when `recordingLimit` is null. A split piece, and a
 * recording with a `split_id`, wait for Premium and use no room. Call inside the transaction that
 * reads the batch.
 */
async function heldRecordingsWithoutRoom(
  db: CrosstuneDb,
  heldIds: ReadonlySet<string>,
  recordingLimit: number | null,
): Promise<string[]> {
  if (recordingLimit === null) return []
  // A held scan has no recordings row, so it is never left out here.
  const held = (await db.recordings.bulkGet([...heldIds])).filter((row) => row !== undefined)
  // The room reads every recording, and most pushes hold none.
  if (held.length === 0) return []
  const room = await readSendingRoom(db, recordingLimit)
  const waitsForPremium = (row: LocalRecording) => row.split_from_id != null || row.split_id != null
  const sendable = held.filter((row) => !waitsForPremium(row)).sort(compareCreation)
  return [...held.filter(waitsForPremium), ...sendable.slice(room)].map((row) => row.id)
}

/** The held recordings and scans, by whether the next push sends them. */
export interface HeldRows {
  sendable: ReadonlySet<string>
  waiting: ReadonlySet<string>
}

/**
 * Sort the held rows by what the next push does with them under the plan's `recordingLimit`, null
 * without one. Compare two reads to learn whether a change to the plan or the rows lets a waiting one
 * go.
 */
export async function readHeldRows(
  db: CrosstuneDb,
  recordingLimit: number | null,
): Promise<HeldRows> {
  return db.transaction('r', db.meta, db.outbox, db.recordings, async () => {
    const sendable = await getLocalOnlyRows(db)
    const waiting = new Set(await heldRecordingsWithoutRoom(db, sendable, recordingLimit))
    for (const id of waiting) sendable.delete(id)
    return { sendable, waiting }
  })
}

/**
 * The oldest queued changes first, at most `limit`. `recordingLimit` is the plan's, null without
 * one. The room it leaves beside the server's recordings is read with the batch, so a recording the
 * server just took uses its place: the held recordings past it stay out, and held scans go. Any
 * upsert of a row in `skip` stays out too, but keeps the place it holds in that room, so a newer
 * recording never passes an older one. Every upsert that names a recording left out stays
 * out with it, since the server refuses it without that recording. A delete always goes, so a
 * local-only row never blocks its own removal. An entry whose row key is in `holdBack` stays out,
 * delete or not.
 */
export async function pendingBatch(
  db: CrosstuneDb,
  limit = PUSH_BATCH_SIZE,
  {
    recordingLimit,
    skip,
    holdBack = new Set(),
  }: {
    recordingLimit: number | null
    skip?: ReadonlySet<string>
    holdBack?: ReadonlySet<string>
  } = { recordingLimit: null },
): Promise<OutboxEntry[]> {
  // One read, so the holds and the queue it filters agree.
  return db.transaction('r', db.meta, db.outbox, db.recordings, async () => {
    const left = new Set(skip)
    for (const id of (await readHeldRows(db, recordingLimit)).waiting) left.add(id)
    const entries = db.outbox.orderBy('seq')
    if (left.size === 0 && holdBack.size === 0) return entries.limit(limit).toArray()
    return entries
      .filter((entry) => {
        if (holdBack.has(rowKey(entry.table, entry.row_id))) return false
        const localOnlyId = isFileTable(entry.table) ? entry.row_id : dependentRecordingId(entry)
        return entry.op === 'delete' || localOnlyId === null || !left.has(localOnlyId)
      })
      .limit(limit)
      .toArray()
  })
}

/** Queued changes other than events such as plays: the ones worth a sync of their own. */
export function countUnsentChanges(db: CrosstuneDb): Promise<number> {
  return db.outbox.filter((entry) => !isEventTable(entry.table)).count()
}
