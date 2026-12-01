import { scansLive } from './scans'
import { getMeta, setMeta } from './meta'
import { pendingByRow } from './outbox'
import { rowsTable, type CrosstuneDb } from './schema'
import { rowKey, type PREMIUM_TABLES } from './types'

/** The tables whose rows own a file on this device: a recording's audio and a scan's image. */
export type FileTable = (typeof PREMIUM_TABLES)[number]

/**
 * The rows this device deleted while their file was not uploaded yet, by row key. The file stays
 * until the server confirms the delete, since a refused delete brings the row back and the file
 * is the only copy. Each holds null when the row queued its own delete, or else the
 * `server_seq` the row held at the delete, which only a server write to the row moves.
 */
const META_FILES_AWAITING_DELETE = 'files_awaiting_delete'

type AwaitedDeletes = Record<string, number | null>

function readAwaited(db: CrosstuneDb): Promise<AwaitedDeletes> {
  return getMeta<AwaitedDeletes>(db, META_FILES_AWAITING_DELETE, {})
}

/**
 * Keep the unsent files of rows this device just tombstoned until the server confirms each
 * delete. Pass only rows this write turned from live to deleted: a row already deleted would
 * record a `server_seq` that no server write moves again, and its file would never drop. Such a
 * row replaces any earlier record, which belonged to a delete the server refused. Call inside
 * the delete's transaction, which covers `meta`, after the tombstones and their queued deletes.
 */
export async function keepFilesUntilDeleteConfirmed(
  db: CrosstuneDb,
  table: FileTable,
  ids: readonly string[],
): Promise<void> {
  if (ids.length === 0) return
  const rows = await rowsTable(db, table).bulkGet([...ids])
  const pending = await pendingByRow(db, [table])
  const awaited = await readAwaited(db)
  for (const [i, id] of ids.entries()) {
    const key = rowKey(table, id)
    awaited[key] = pending.has(key) ? null : (rows[i]?.server_seq ?? 0)
  }
  await setMeta(db, META_FILES_AWAITING_DELETE, awaited)
}

/** Where each awaited delete of one table stands. */
export interface FileDeleteStates {
  /** Rows still deleted here whose delete the server has not confirmed: their file stays. */
  waiting: Set<string>
  /** Rows the server holds deleted: their file can go. */
  confirmed: Set<string>
  /** Rows live again, because the server refused the delete: their file uploads as before. */
  live: Set<string>
}

/**
 * Sort the awaited deletes of `table`, the one rule that decides whether a kept file still holds
 * the only copy: the transfer pass drops a file only once its delete is confirmed, and sign-out
 * counts every other kept file as unsent. A confirmed row is a tombstone here with no change
 * queued. A row that queued its own delete needs nothing more: that delete settled. A row
 * deleted only through its parent's delete, such as a scan under a deleted tune, also needs a
 * `server_seq` other than at the delete, or one of 0 for a row the server never stored: a
 * refused tune delete leaves its scans deleted here with nothing queued until a pull brings them
 * back. Call inside a transaction that covers `meta`, the outbox, the table, and for scans the
 * tunes.
 */
export async function readFileDeleteStates(
  db: CrosstuneDb,
  table: FileTable,
): Promise<FileDeleteStates> {
  const states: FileDeleteStates = { waiting: new Set(), confirmed: new Set(), live: new Set() }
  const prefix = rowKey(table, '')
  const awaited = Object.entries(await readAwaited(db))
    .filter(([key]) => key.startsWith(prefix))
    .map(([key, serverSeq]) => ({ id: key.slice(prefix.length), serverSeq }))
  if (awaited.length === 0) return states
  const ids = awaited.map(({ id }) => id)
  let rows: ({ server_seq: number; deleted_at: string | null } | undefined)[]
  let live: boolean[]
  if (table === 'scans') {
    const scans = await db.scans.bulkGet(ids)
    rows = scans
    live = await scansLive(db, scans)
  } else {
    const recordings = await db.recordings.bulkGet(ids)
    rows = recordings
    live = recordings.map((row) => row !== undefined && !row.deleted_at)
  }
  const pending = await pendingByRow(db, [table])
  for (const [i, { id, serverSeq }] of awaited.entries()) {
    const row = rows[i]
    if (live[i]) {
      states.live.add(id)
      continue
    }
    // A scan stored live under a tune still deleted here reads as not live, yet the tune's
    // delete may still be refused, so only the row's own tombstone confirms.
    const deletedHere = row === undefined || row.deleted_at != null
    const serverWrote =
      serverSeq === null || serverSeq === 0 || row === undefined || row.server_seq !== serverSeq
    if (deletedHere && serverWrote && !pending.has(rowKey(table, id))) states.confirmed.add(id)
    else states.waiting.add(id)
  }
  return states
}

/** Stop awaiting the deletes of `ids`, once their files dropped or their rows came back. Call
 * inside a transaction that covers `meta`. */
export async function forgetFileDeletes(
  db: CrosstuneDb,
  table: FileTable,
  ids: readonly string[],
): Promise<void> {
  if (ids.length === 0) return
  const awaited = await readAwaited(db)
  let changed = false
  for (const id of ids) {
    const key = rowKey(table, id)
    if (key in awaited) {
      delete awaited[key]
      changed = true
    }
  }
  if (changed) await setMeta(db, META_FILES_AWAITING_DELETE, awaited)
}
