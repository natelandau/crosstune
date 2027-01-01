import type { Table } from 'dexie'
import { v7 as uuidv7 } from 'uuid'
import { addCascaded, enqueue, pendingFor } from '../db/outbox'
import { rowsTable, syncTables, type CrosstuneDb } from '../db/schema'
import {
  toChangeData,
  type AIPermission,
  type LocalRows,
  type RowRef,
  type SyncTableName,
} from '../db/types'
import { RowGoneError } from './messages'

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

/** A write that touches the local audio and scan files and the list of local-only rows as well
 * as the synced tables, such as a delete that cascades to recordings or scans. */
export function recordingTx<T>(db: CrosstuneDb, fn: () => Promise<T>): Promise<T> {
  return writeTx(db, fn, [db.recording_files, db.recording_chunks, db.scan_files, db.meta])
}

/**
 * The row a read found, for a command that cannot go on without it.
 *
 * @param missing - The message that says what is gone.
 * @throws RowGoneError when the row is absent or deleted.
 */
export function liveRow<T extends { deleted_at: string | null }>(
  row: T | undefined,
  missing: string,
): T {
  if (!row || row.deleted_at) throw new RowGoneError(missing)
  return row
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

/**
 * Store a row and queue its upsert, returning the updated_at it was stored with. Call inside
 * writeTx.
 *
 * @param options.resend - True to mark the upsert as a revival's re-send of a row the musician
 *   did not change.
 * @param options.answered - The AI answers of a settings row that the person gives with this write.
 *   The push leaves out every other one.
 */
export async function putRow<T extends SyncTableName>(
  db: CrosstuneDb,
  table: T,
  row: LocalRows[T],
  { resend = false, answered = [] }: { resend?: boolean; answered?: readonly AIPermission[] } = {},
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
    ...(resend && { resend: true }),
    ...(answered.length > 0 && {
      answered_at: Object.fromEntries(answered.map((answer) => [answer, stamped.updated_at])),
    }),
  })
  return stamped.updated_at
}

/**
 * Soft-delete a row and queue its delete. A queued change for the row always becomes a delete
 * at the tombstone's stamp, never a dropped entry: the server may still hold the row under
 * another parent, where a parent's cascade never reaches it. Returns the stamp the tombstone
 * carries, or null when the row was missing or already deleted.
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
): Promise<string | null> {
  const rows = rowsTable(db, table)
  const row = await rows.get(id)
  if (!row || row.deleted_at) return null
  const queueDelete = enqueueDelete || (await pendingFor(db, table, id)) !== undefined
  const stamp = nextUpdatedAt(row.updated_at, at)
  await rows.put({ ...row, deleted_at: stamp, updated_at: stamp } as LocalRows[T])
  if (queueDelete) {
    await enqueue(db, { table, row_id: id, op: 'delete', updated_at: stamp, data: null })
  }
  return stamp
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
