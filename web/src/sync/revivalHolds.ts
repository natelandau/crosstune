import { getMeta, setMeta } from '../db/meta'
import type { CrosstuneDb } from '../db/schema'
import { rowKey, type LocalRow, type SyncTableName } from '../db/types'
import { compareIds } from '../text/compareIds'

/**
 * The `meta` key for the tunes this device keeps live through pulls while a queued edit that
 * brings them back waits for its push result, each with the rows pulls kept for it. Stored, not
 * kept in memory, because the tune's tombstone and its dependents' tombstones can arrive on
 * different pages or across a restart.
 */
export const REVIVAL_HOLDS_KEY = 'revival_holds'

/**
 * A row a pull kept for a held tune instead of storing what it pulled. Releasing the hold
 * without a revival stores `pulled`, the server's state, but only while the local row still
 * carries `kept_updated_at`: a newer pulled or local write since then wins.
 */
export interface KeptRow {
  table: SyncTableName
  id: string
  kept_updated_at: string
  pulled: LocalRow
}

/** A tune held live through pulls, with the rows pulls kept for it. */
export interface RevivalHold {
  tune_id: string
  kept_rows: KeptRow[]
}

/** Read the holds, in tune id order. Call inside the transaction that acts on them. */
export function readRevivalHolds(db: CrosstuneDb): Promise<RevivalHold[]> {
  return getMeta<RevivalHold[]>(db, REVIVAL_HOLDS_KEY, [])
}

/** Store `holds` in tune id order. Call inside the transaction that read them. */
export async function writeRevivalHolds(
  db: CrosstuneDb,
  holds: readonly RevivalHold[],
): Promise<void> {
  const sorted = [...holds].sort((a, b) => compareIds(a.tune_id, b.tune_id))
  await setMeta(db, REVIVAL_HOLDS_KEY, sorted)
}

/** The held tune ids. Call inside the transaction that acts on them. */
export async function heldTuneIds(db: CrosstuneDb): Promise<Set<string>> {
  return new Set((await readRevivalHolds(db)).map((hold) => hold.tune_id))
}

/**
 * Read the holds, apply `change`, and store its result unless it returns the same array. Call
 * inside the transaction that acts on them.
 */
export async function changeRevivalHolds(
  db: CrosstuneDb,
  change: (holds: RevivalHold[]) => RevivalHold[],
): Promise<void> {
  const holds = await readRevivalHolds(db)
  const next = change(holds)
  if (next !== holds) await writeRevivalHolds(db, next)
}

/** `holds` with a hold, with no rows kept yet, on each of `tuneIds` not held already. Returns
 * `holds` itself when every one is held. */
export function withHolds(holds: RevivalHold[], tuneIds: Iterable<string>): RevivalHold[] {
  const held = new Set(holds.map((hold) => hold.tune_id))
  const added = [...new Set(tuneIds)].filter((id) => !held.has(id))
  if (added.length === 0) return holds
  return [...holds, ...added.map((tuneId) => ({ tune_id: tuneId, kept_rows: [] }))]
}

/** `holds` without the holds on `tuneIds` and the rows kept for them. Returns `holds` itself
 * when none of them is held. */
export function withoutHolds(holds: RevivalHold[], tuneIds: ReadonlySet<string>): RevivalHold[] {
  const left = holds.filter((hold) => !tuneIds.has(hold.tune_id))
  return left.length === holds.length ? holds : left
}

/**
 * `holds` with `kept` recorded, by tune: each row replaces any row kept for the same table and
 * id, under whichever tune that was kept for. Returns `holds` itself when `kept` is empty.
 * Throws when `kept` names a tune `holds` does not hold, since its rows would be lost.
 */
export function withKeptRows(
  holds: RevivalHold[],
  kept: ReadonlyMap<string, readonly KeptRow[]>,
): RevivalHold[] {
  if (kept.size === 0) return holds
  const held = new Set(holds.map((hold) => hold.tune_id))
  for (const [tuneId, rows] of kept) {
    const row = rows[0]
    if (row !== undefined && !held.has(tuneId)) {
      throw new Error(`Expected tune ${tuneId} held to keep ${row.table} ${row.id}, found no hold`)
    }
  }
  const replaced = new Set(
    [...kept.values()].flatMap((rows) => rows.map((row) => rowKey(row.table, row.id))),
  )
  return holds.map((hold) => ({
    tune_id: hold.tune_id,
    kept_rows: [
      ...hold.kept_rows.filter((row) => !replaced.has(rowKey(row.table, row.id))),
      ...(kept.get(hold.tune_id) ?? []),
    ],
  }))
}

/** Add `row` to the rows kept for `tuneId` in `kept`. */
export function addKeptRow(kept: Map<string, KeptRow[]>, tuneId: string, row: KeptRow): void {
  const rows = kept.get(tuneId) ?? []
  rows.push(row)
  kept.set(tuneId, rows)
}

/**
 * Forget the holds on `tuneIds` and the rows kept for them, leaving the rows as they are. Call
 * once the tune's revival settled or the tune was deleted locally, inside that write's
 * transaction.
 */
export async function clearRevivalHolds(
  db: CrosstuneDb,
  tuneIds: ReadonlySet<string>,
): Promise<void> {
  await changeRevivalHolds(db, (holds) => withoutHolds(holds, tuneIds))
}
