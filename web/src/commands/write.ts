import type { Table } from 'dexie'
import { v7 as uuidv7 } from 'uuid'
import { addCascaded, enqueue, pendingFor } from '../db/outbox'
import { rowsTable, syncTables, type CrosstuneDb } from '../db/schema'
import { toChangeData, type LocalRows, type RowRef, type SyncTableName } from '../db/types'

export function now(): string {
  return new Date().toISOString()
}

export function newId(): string {
  return uuidv7()
}

/** Drop undefined keys so a partial patch never blanks a field. */
export function defined<T extends object>(patch: Partial<T>): Partial<T> {
  return Object.fromEntries(
    Object.entries(patch).filter(([, value]) => value !== undefined),
  ) as Partial<T>
}

/**
 * The transaction every synced write runs in. It spans the synced tables and the outbox, so a
 * row and its queued change commit together, plus any device-local tables the write also
 * touches, such as the audio or scan files.
 */
export function writeTx<T>(
  db: CrosstuneDb,
  fn: () => Promise<T>,
  local: readonly Table[] = [],
): Promise<T> {
  return db.transaction('rw', [...syncTables(db), db.outbox, ...local], fn)
}

/** A write that touches the local audio tables and the Premium holds as well as the synced
 * ones. */
export function recordingTx<T>(db: CrosstuneDb, fn: () => Promise<T>): Promise<T> {
  return writeTx(db, fn, [db.recording_files, db.recording_chunks, db.meta])
}

/** Rows that have not been tombstoned, in position order. */
export function activeByPosition<T extends { deleted_at: string | null; position: number }>(
  rows: T[],
): T[] {
  return rows.filter((row) => !row.deleted_at).sort((a, b) => a.position - b.position)
}

/** One past the highest position among the given rows. */
export function nextPosition(rows: { position: number }[]): number {
  return rows.reduce((max, row) => Math.max(max, row.position + 1), 0)
}

/**
 * The timestamp for a write to a row last stamped `stored`: `requested`, or one millisecond
 * past `stored` when that is not earlier. Both the push guard and the server's strictly-newer
 * rule tell two writes to one row apart only by updated_at, so a tie would drop the second.
 */
export function nextUpdatedAt(stored: string | undefined, requested: string): string {
  if (stored === undefined) return requested
  const floor = Date.parse(stored) + 1
  return Date.parse(requested) >= floor ? requested : new Date(floor).toISOString()
}

/** Store a row and queue its upsert, returning the updated_at it was stored with. Call inside
 * writeTx. */
export async function putRow<T extends SyncTableName>(
  db: CrosstuneDb,
  table: T,
  row: LocalRows[T],
): Promise<string> {
  const rows = rowsTable(db, table)
  const stored = await rows.get(row.id)
  const stamped = { ...row, updated_at: nextUpdatedAt(stored?.updated_at, row.updated_at) }
  await rows.put(stamped)
  await enqueue(db, {
    table,
    row_id: row.id,
    op: 'upsert',
    updated_at: stamped.updated_at,
    data: toChangeData(stamped, table),
  })
  return stamped.updated_at
}

/**
 * Soft-delete a row and queue its delete. A queued change for the row always becomes a delete
 * at the tombstone's stamp, never a dropped entry: the server may still hold the row under
 * another parent, where a parent's cascade never reaches it. Returns whether the row was live
 * and is now tombstoned.
 *
 * @param options.enqueueDelete - False for a dependent that a cascading parent's delete covers
 *   on the server: such a row with no queued change queues nothing.
 */
export async function tombstone<T extends SyncTableName>(
  db: CrosstuneDb,
  table: T,
  id: string,
  at: string,
  { enqueueDelete = true }: { enqueueDelete?: boolean } = {},
): Promise<boolean> {
  const row = await rowsTable(db, table).get(id)
  if (!row || row.deleted_at) return false
  const queueDelete = enqueueDelete || (await pendingFor(db, table, id)) !== undefined
  await markDeleted(db, table, row, at, queueDelete)
  return true
}

/** Soft-delete a live row, and queue its delete when `queueDelete`. */
async function markDeleted<T extends SyncTableName>(
  db: CrosstuneDb,
  table: T,
  row: LocalRows[T],
  at: string,
  queueDelete: boolean,
): Promise<void> {
  const stamp = nextUpdatedAt(row.updated_at, at)
  await rowsTable(db, table).put({ ...row, deleted_at: stamp, updated_at: stamp } as LocalRows[T])
  if (queueDelete) {
    await enqueue(db, { table, row_id: row.id, op: 'delete', updated_at: stamp, data: null })
  }
}

/**
 * Soft-delete every row whose `index` equals `value`: the dependents of a cascading parent,
 * so a delete is queued only for a row that has a queued change. Adds a ref to each row it
 * tombstones to `cascaded`, for `nameCascaded` to put on the parent's change. Returns the ids
 * of every row the index matched.
 */
export async function tombstoneWhere<T extends SyncTableName>(
  db: CrosstuneDb,
  table: T,
  index: string,
  value: string,
  at: string,
  cascaded: RowRef[],
): Promise<string[]> {
  const rows = await rowsTable(db, table).where(index).equals(value).toArray()
  const ids = rows.map((row) => row.id)
  const queued = await db.outbox
    .where('[table+row_id]')
    .anyOf(ids.map((id) => [table, id]))
    .toArray()
  const pending = new Set(queued.map((entry) => entry.row_id))
  for (const row of rows) {
    if (row.deleted_at) continue
    await markDeleted(db, table, row, at, pending.has(row.id))
    cascaded.push({ table, id: row.id })
  }
  return ids
}

/**
 * Name the dependents a delete tombstoned locally on the deleted row's queued change, so the
 * server sends back any of them it still holds live: the local cascade guesses the server's,
 * and another device's write can make that guess wrong. Call after the dependents are
 * tombstoned, inside the same `writeTx`.
 */
export async function nameCascaded(
  db: CrosstuneDb,
  table: SyncTableName,
  id: string,
  cascaded: readonly RowRef[],
): Promise<void> {
  if (cascaded.length === 0) return
  const pending = await pendingFor(db, table, id)
  if (pending) {
    await addCascaded(db, pending, cascaded)
    return
  }
  // A row already deleted and pushed has no queued change. A delete at its stored stamp
  // changes nothing on the server and still carries the refs.
  const row = await rowsTable(db, table).get(id)
  if (!row?.deleted_at) {
    const found = row ? 'a live row' : 'no row'
    throw new Error(`Expected ${table} ${id} to be deleted locally, got ${found}`)
  }
  await enqueue(db, {
    table,
    row_id: id,
    op: 'delete',
    updated_at: row.updated_at,
    data: null,
    cascaded: [...cascaded],
  })
}
