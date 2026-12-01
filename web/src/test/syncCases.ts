import { expect } from 'vitest'
import {
  getEventsCursor,
  getLocalOnlyRows,
  getPullCursor,
  keepLocalUntilSubscribed,
  setEventsCursor,
  setPullCursor,
} from '../db/meta'
import { enqueue } from '../db/outbox'
import type { CrosstuneDb } from '../db/schema'
import { rowsTable } from '../db/schema'
import type { LocalRow, OutboxEntry, SyncTableName } from '../db/types'
import { localTuneIdOf } from '../sync/revival'
import {
  readRevivalHolds,
  writeRevivalHolds,
  type KeptRow,
  type RevivalHold,
} from '../sync/revivalHolds'
import { compareIds } from '../text/compareIds'
import { expectSameInstant, ISO_TIMESTAMP } from './sharedCases'

type WireRow = Record<string, unknown> & { id: string }
type QueuedEntry = Omit<OutboxEntry, 'seq'>
/** A queued change as a case states it: the re-send mark is `resent: true`, left off otherwise. */
type CaseEntry = Omit<QueuedEntry, 'resend'> & { resent?: true }

/**
 * A row a hold kept as a case states it: the local `updated_at` when it was kept, and the
 * `deleted_at` of the pulled tombstone it drops to, or null for a recording kept filed.
 */
export interface CaseKeptRow {
  table: SyncTableName
  id: string
  updated_at: string
  deleted_at: string | null
}

/**
 * A local database as the fixtures/sync-pull, fixtures/sync-events, fixtures/sync-push-results,
 * fixtures/sync-engine, fixtures/delete-cascade, and fixtures/revival cases state it, with the
 * recordings and scans kept local until subscribed, the tunes held for a revival, and the fields
 * no stored row of a table may carry.
 */
export interface LocalState {
  rows: Record<string, WireRow[]>
  outbox: CaseEntry[]
  pull_cursor: number
  events_cursor: number
  local_only?: string[]
  revival_holds?: string[]
  revival_kept_rows?: CaseKeptRow[]
  absent_fields?: Record<string, string[]>
}

/** One page of the pull or the events pull, as a case states it. */
export interface SyncPage {
  rows: { table: string; row: WireRow }[]
  next_since: number
}

export interface SyncPageCase {
  local: LocalState
  page: SyncPage
}

/** The entry with its `cascaded` refs in table, then id, order, the order a case lists them
 * in, since the refs compare as a set. An empty list and an absent one differ. */
export function withSortedCascaded(entry: QueuedEntry): QueuedEntry {
  if (entry.cascaded === undefined) return entry
  const key = (ref: { table: string; id: string }) => `${ref.table}\u0000${ref.id}`
  const sorted = [...entry.cascaded].sort((a, b) =>
    key(a) < key(b) ? -1 : key(a) > key(b) ? 1 : 0,
  )
  return { ...entry, cascaded: sorted }
}

/** The queued changes in queue order, without their `seq`, as a case states them. */
export async function queuedEntries(db: CrosstuneDb): Promise<QueuedEntry[]> {
  const queued = await db.outbox.orderBy('seq').toArray()
  return queued.map(({ seq: _seq, ...entry }) => withSortedCascaded(entry))
}

/** The stored kept row a case's kept row stands for. The row it drops to is the local row as
 * the pulled tombstone or unfiling left it on the server. */
async function keptRowFromCase(db: CrosstuneDb, row: CaseKeptRow): Promise<KeptRow> {
  const local = (await rowsTable(db, row.table).get(row.id)) as LocalRow | undefined
  if (local === undefined) throw new Error(`Expected kept ${row.table} ${row.id} to be stored`)
  const pulled: LocalRow =
    row.deleted_at === null
      ? ({ ...local, updated_at: row.updated_at, tune_id: null } as LocalRow)
      : { ...local, updated_at: row.deleted_at, deleted_at: row.deleted_at }
  return { table: row.table, id: row.id, kept_updated_at: row.updated_at, pulled }
}

/** The holds a case states, each kept row under the tune its stored row belongs to. */
async function holdsFromCase(db: CrosstuneDb, local: LocalState): Promise<RevivalHold[]> {
  const holds = (local.revival_holds ?? []).map((tuneId) => ({ tune_id: tuneId, kept_rows: [] }))
  const byTune = new Map(holds.map((hold): [string, KeptRow[]] => [hold.tune_id, hold.kept_rows]))
  for (const row of local.revival_kept_rows ?? []) {
    const tuneId = await localTuneIdOf(db, row.table, row.id)
    const kept = tuneId === null ? undefined : byTune.get(tuneId)
    if (kept === undefined) {
      throw new Error(`Expected kept ${row.table} ${row.id} under a held tune, got ${tuneId}`)
    }
    kept.push(await keptRowFromCase(db, row))
  }
  return holds
}

/** Store a case's starting database: its rows, queued changes, holds, and cursors. */
export async function seedLocalState(db: CrosstuneDb, local: LocalState): Promise<void> {
  for (const [table, rows] of Object.entries(local.rows)) await db.table(table).bulkPut(rows)
  for (const { resent, ...entry } of local.outbox) {
    await enqueue(db, resent === true ? { ...entry, resend: true } : entry)
  }
  await keepLocalUntilSubscribed(db, local.local_only ?? [])
  if (local.revival_holds !== undefined || local.revival_kept_rows !== undefined) {
    await writeRevivalHolds(db, await holdsFromCase(db, local))
  }
  await setPullCursor(db, local.pull_cursor)
  await setEventsCursor(db, local.events_cursor)
}

/** The queued entries with each upsert's `data` cut to the keys its expected entry lists, for
 * cases that state only the keys they pin. */
function withListedDataKeys(actual: QueuedEntry[], expected: QueuedEntry[]): QueuedEntry[] {
  return actual.map((entry, index) => {
    const listed = expected[index]?.data
    if (entry.op !== 'upsert' || entry.data === null || listed == null) return entry
    const data = Object.fromEntries(Object.keys(listed).map((key) => [key, entry.data![key]]))
    return { ...entry, data }
  })
}

/**
 * Assert the database matches a case's expected state: the tables it names hold exactly its
 * rows, each compared on the fields the expected row carries, timestamps by instant, no row
 * carries a field listed in `absent_fields`, the holds that count match `local_only`, and the
 * revival holds match `revival_holds`. With `listedDataKeys`, an upsert's `data` compares only
 * on the keys the expected entry lists.
 */
export async function expectLocalState(
  db: CrosstuneDb,
  expected: LocalState,
  { listedDataKeys = false }: { listedDataKeys?: boolean } = {},
): Promise<void> {
  for (const [table, expectedRows] of Object.entries(expected.rows)) {
    const actualRows = (await db.table(table).toArray()) as WireRow[]
    const byId = new Map(actualRows.map((row) => [row.id, row]))
    expect([...byId.keys()].sort(), `${table} ids`).toEqual(
      expectedRows.map((row) => row.id).sort(),
    )
    for (const expectedRow of expectedRows) {
      const actualRow = byId.get(expectedRow.id)!
      for (const [field, value] of Object.entries(expectedRow)) {
        expect(
          Object.hasOwn(actualRow, field),
          `${table} ${expectedRow.id}: field ${field} must be present`,
        ).toBe(true)
        const actual = actualRow[field]
        if (typeof value === 'string' && typeof actual === 'string' && ISO_TIMESTAMP.test(value)) {
          expectSameInstant(actual, value)
        } else {
          expect(actual, `${table} ${expectedRow.id} ${field}`).toEqual(value)
        }
      }
    }
  }
  for (const [table, fields] of Object.entries(expected.absent_fields ?? {})) {
    for (const row of (await db.table(table).toArray()) as WireRow[]) {
      for (const field of fields) {
        expect(Object.hasOwn(row, field), `${table} ${row.id}: field ${field} must be absent`).toBe(
          false,
        )
      }
    }
  }
  const expectedOutbox = expected.outbox.map(withSortedCascaded)
  // The re-send mark is device-local, so the shared cases never state it.
  const queued: CaseEntry[] = (await queuedEntries(db)).map(({ resend, ...entry }) =>
    resend === true ? { ...entry, resent: true } : entry,
  )
  expect(listedDataKeys ? withListedDataKeys(queued, expectedOutbox) : queued).toEqual(
    expectedOutbox,
  )
  if (expected.local_only !== undefined) {
    expect([...(await getLocalOnlyRows(db))].sort(), 'local_only').toEqual(
      [...expected.local_only].sort(),
    )
  }
  const holds = await readRevivalHolds(db)
  if (expected.revival_kept_rows !== undefined) {
    const kept = holds
      .flatMap((hold) => hold.kept_rows)
      .map((row): CaseKeptRow => ({
        table: row.table,
        id: row.id,
        updated_at: row.kept_updated_at,
        deleted_at: row.pulled.deleted_at,
      }))
    const order = (row: CaseKeptRow) => `${row.table}\u0000${row.id}`
    const sorted = (rows: CaseKeptRow[]) => [...rows].sort((a, b) => compareIds(order(a), order(b)))
    expect(sorted(kept), 'revival_kept_rows').toEqual(sorted(expected.revival_kept_rows))
  }
  if (expected.revival_holds !== undefined) {
    expect(holds.map((hold) => hold.tune_id).sort(), 'revival_holds').toEqual(
      [...expected.revival_holds].sort(),
    )
  }
  expect(await getPullCursor(db)).toBe(expected.pull_cursor)
  expect(await getEventsCursor(db)).toBe(expected.events_cursor)
}
