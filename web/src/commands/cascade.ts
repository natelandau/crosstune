import { CASCADE_EDGES } from '../api/vocabulary'
import { releaseLocalOnlyRows } from '../db/meta'
import { pendingFor } from '../db/outbox'
import { keepFilesUntilDeleteConfirmed } from '../db/fileDeletes'
import { deleteChunks, hasLocalAudio, isNotUploaded, type RecordingFile } from '../db/recordings'
import { rowsTable, type CrosstuneDb } from '../db/schema'
import { isFileTable, rowKey, type RowRef, type SyncTableName } from '../db/types'
import { compareTimestamps } from '../sync/timestamps'
import { nameCascaded, tombstone } from './write'

/** A ref to a row the local cascade tombstoned, which is always a synced row. */
type CascadedRef = RowRef & { table: SyncTableName }

/**
 * Delete a row the way the server's cascade does, so every delete command agrees with it.
 * Tombstones the row and queues its delete, tombstones every dependent the published graph
 * deletes, and unfiles in place every row it keeps, such as a deleted tune's recordings. The
 * row's delete is stamped past the newest of the row and every dependent it tombstones, so no
 * edit this device made to them is newer than the delete, even under a lagging clock. Names
 * the tombstoned dependents on the row's queued delete and returns them, each row's own
 * dependents ahead of it. Call inside `recordingTx`, which covers the local files it drops. A
 * command that deletes tunes also clears their revival holds, once for all of them.
 *
 * Call it from an `async` transaction callback that awaits it: a plain arrow that returns its
 * promise has failed with `PrematureCommitError`.
 */
export async function deleteCascading(
  db: CrosstuneDb,
  table: SyncTableName,
  id: string,
  at: string,
): Promise<RowRef[]> {
  const cascaded: CascadedRef[] = []
  const newest = await cascadeFrom(db, table, id, at, cascaded)
  const stamp = await tombstone(db, table, id, newest)
  // A row already deleted before this write leaves its files to the transfer pass, which
  // already settles a tombstone that arrived some other way.
  await dropLocalFiles(db, stamp === null ? cascaded : [{ table, id }, ...cascaded])
  await releaseDeletedLocalOnlyRows(db, [{ table, id }, ...cascaded])
  await nameCascaded(db, table, id, cascaded)
  return cascaded
}

/**
 * Delete a row's dependents and unfile its kept rows locally, as the server's cascade already
 * did, and release the local-only ones it deletes. A dependent queues a delete only when it
 * already has a queued change. Rows in `keep`, by row key, stay as they are, while their own
 * dependents are still walked. Call to bring the device to the server's state for a row the
 * server deleted, inside a transaction that covers `meta`. Leaves the device files of the rows
 * it deletes to the transfer pass, which drops every file whose row is deleted.
 */
export async function deleteDependentsLocally(
  db: CrosstuneDb,
  table: SyncTableName,
  id: string,
  at: string,
  keep: ReadonlySet<string> = new Set(),
): Promise<void> {
  const cascaded: CascadedRef[] = []
  await cascadeFrom(db, table, id, at, cascaded, keep)
  await releaseDeletedLocalOnlyRows(db, cascaded)
}

async function releaseDeletedLocalOnlyRows(
  db: CrosstuneDb,
  deleted: readonly RowRef[],
): Promise<void> {
  await releaseLocalOnlyRows(
    db,
    deleted.filter((ref) => isFileTable(ref.table)).map((ref) => ref.id),
  )
}

const PARENT_TABLES: ReadonlySet<string> = new Set(CASCADE_EDGES.map((edge) => edge.parent))

/**
 * Whether a delete of a `table` row reaches other rows. Ask before awaiting a walk below each of
 * many rows: a browser commits a transaction early when many awaits pass with no database request.
 */
export function hasDependents(table: SyncTableName): boolean {
  return PARENT_TABLES.has(table)
}

/**
 * Walk the graph below one row depth first. A kept row is unfiled to the state the server
 * writes: the column cleared, `updated_at` unchanged, and no queued change. A dependent queues
 * its own delete only when it has a queued change, since the parent's delete covers it, except a
 * user tune, whose queued edit is dropped instead. A row
 * in `keep` is left as it is. Returns the newest of `at` and the stamps the walk tombstoned
 * with, to stamp the root's delete from: each of those is already past its row's stamp before
 * the delete, so the root's `nextUpdatedAt` over it lands past every stamp those rows held.
 */
async function cascadeFrom(
  db: CrosstuneDb,
  table: SyncTableName,
  id: string,
  at: string,
  cascaded: CascadedRef[],
  keep: ReadonlySet<string> = new Set(),
): Promise<string> {
  let newest = at
  for (const edge of CASCADE_EDGES) {
    if (edge.parent !== table) continue
    if (edge.action === 'unfile') {
      const rows = rowsTable(db, edge.child)
      for (const row of await rows.where(edge.column).equals(id).toArray()) {
        if (row.deleted_at || keep.has(rowKey(edge.child, row.id))) continue
        await rows.put({ ...row, [edge.column]: null })
      }
      continue
    }
    const childIds = await rowsTable(db, edge.child).where(edge.column).equals(id).primaryKeys()
    // A dependent already deleted may still hold live rows of its own, so the walk visits it.
    for (const childId of childIds) {
      if (hasDependents(edge.child)) {
        newest = later(newest, await cascadeFrom(db, edge.child, childId, at, cascaded, keep))
      }
      if (keep.has(rowKey(edge.child, childId))) continue
      if (edge.child === 'user_tunes') await dropQueuedUserTuneEdit(db, childId)
      const stamp = await tombstone(db, edge.child, childId, at, { enqueueDelete: false })
      if (stamp !== null) {
        cascaded.push({ table: edge.child, id: childId })
        newest = later(newest, stamp)
      }
    }
  }
  return newest
}

/**
 * Drop a user tune's queued edit ahead of its tune's delete, which names the user tune in
 * `cascaded`. A user tune never moves to another tune, so the tune's delete always covers it on
 * the server. Turned into a delete of its own, the edit would read there as the musician
 * removing the user tune, which a later revival of the tune never restores. A queued delete is
 * the musician's own and stays.
 */
async function dropQueuedUserTuneEdit(db: CrosstuneDb, id: string): Promise<void> {
  const pending = await pendingFor(db, 'user_tunes', id)
  if (pending?.op === 'upsert' && pending.seq !== undefined) await db.outbox.delete(pending.seq)
}

function later(a: string, b: string): string {
  return compareTimestamps(b, a) > 0 ? b : a
}

/**
 * Drop the device's own files for rows this write tombstoned: a recording's audio and a scan's
 * image. A file the server does not have yet stays until the server confirms the delete, since
 * a refused delete brings the row back and this file is the only copy. The transfer pass drops
 * it then.
 */
async function dropLocalFiles(db: CrosstuneDb, deleted: readonly RowRef[]): Promise<void> {
  const unsentRecordings: string[] = []
  const unsentScans: string[] = []
  for (const { table, id } of deleted) {
    if (table === 'recordings') {
      const file = await db.recording_files.get(id)
      if (isUnsentAudio(file)) {
        unsentRecordings.push(id)
        // The service worker sends a hand-off without reading the row, so a deleted row's
        // file must not hold one. A refused delete starts the upload over with a new slot.
        if (file.handoff) {
          await db.recording_files.update(id, { local_state: 'captured', handoff: null })
        }
        continue
      }
      await db.recording_files.delete(id)
      await deleteChunks(db, id)
    } else if (table === 'scans') {
      if ((await db.scan_files.get(id))?.origin === 'captured') {
        unsentScans.push(id)
        continue
      }
      await db.scan_files.delete(id)
    }
  }
  await keepFilesUntilDeleteConfirmed(db, 'recordings', unsentRecordings)
  await keepFilesUntilDeleteConfirmed(db, 'scans', unsentScans)
}

/** Whether a recording file holds audio the server does not have, past its capture. */
function isUnsentAudio(file: RecordingFile | undefined): file is RecordingFile {
  return hasLocalAudio(file) && isNotUploaded(file) && file.local_state !== 'capturing'
}
