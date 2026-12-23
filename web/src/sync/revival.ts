import type { Table } from 'dexie'
import type { ChangeResult, PullRow } from '../api/types'
import { CASCADE_EDGES, type CascadeEdge } from '../api/vocabulary'
import { deleteDependentsLocally, hasDependents } from '../commands/cascade'
import { putRow, tombstone } from '../commands/write'
import { pendingByRow, pendingFor } from '../db/outbox'
import { rowsTable, type CrosstuneDb } from '../db/schema'
import {
  rowKey,
  type LocalRow,
  type LocalRows,
  type OutboxEntry,
  type SyncTableName,
} from '../db/types'
import {
  addKeptRow,
  readRevivalHolds,
  withHolds,
  withKeptRows,
  withoutHolds,
  writeRevivalHolds,
  type KeptRow,
  type RevivalHold,
} from './revivalHolds'
import { compareTimestamps } from './timestamps'
import { compareIds } from '../text/compareIds'

/**
 * Whether a row from the server is live. A row with no `deleted_at` reads as live, so a server
 * that leaves the key out never makes a live row look deleted.
 */
function isLiveRow(row: object): boolean {
  return !('deleted_at' in row) || row.deleted_at == null
}

/** A row's string field, or null when the row leaves it out or holds anything else. */
function stringField(row: object, column: string): string | null {
  const value = (row as Record<string, unknown>)[column]
  return typeof value === 'string' ? value : null
}

/**
 * The tables a hold keeps rows of, each with the edge from its parent: every table a tune delete
 * reaches by `delete` edges, but scans, which a revival never brings back, and the tables those
 * edges' rows unfile, which stay filed under the held tune.
 */
const KEPT_EDGES: ReadonlyMap<string, CascadeEdge> = (() => {
  const edges = new Map<string, CascadeEdge>()
  const parents: string[] = ['tunes']
  for (let parent = parents.pop(); parent !== undefined; parent = parents.pop()) {
    for (const edge of CASCADE_EDGES) {
      if (edge.parent !== parent || edge.child === 'scans' || edges.has(edge.child)) continue
      edges.set(edge.child, edge)
      if (edge.action === 'delete') parents.push(edge.child)
    }
  }
  return edges
})()

/**
 * The local tune a row of `table` belongs to, climbing the cascade edges a hold keeps, or null
 * for a table a hold never keeps or a row not stored here. Call to learn which hold a row
 * falls under.
 */
export async function localTuneIdOf(
  db: CrosstuneDb,
  table: string,
  id: string,
): Promise<string | null> {
  if (table === 'tunes') return id
  const edge = KEPT_EDGES.get(table)
  if (edge === undefined) return null
  const row = await rowsTable(db, edge.child).get(id)
  const parentId = row === undefined ? null : stringField(row, edge.column)
  return parentId === null ? null : localTuneIdOf(db, edge.parent, parentId)
}

/** The edge that unfiles `table`'s rows under a held tune, if any. */
function unfileEdgeOf(table: string): CascadeEdge | undefined {
  const edge = KEPT_EDGES.get(table)
  return edge?.action === 'unfile' ? edge : undefined
}

/** Whether a row from the server is live and filed under no parent. */
function isUnfiled(edge: CascadeEdge, row: object): boolean {
  return isLiveRow(row) && stringField(row, edge.column) === null
}

/**
 * Whether the server's row is unfiled and newer than the local one. A tune delete unfiles a row
 * without moving its `updated_at`, so a newer one is another device's later write, whatever it
 * changed: the row is stored as the server sent it and never sent again with a revived tune.
 */
function isUnfiledByNewerWrite(
  edge: CascadeEdge,
  row: { updated_at: string },
  local: { updated_at: string },
): boolean {
  return isUnfiled(edge, row) && compareTimestamps(row.updated_at, local.updated_at) > 0
}

/** Where a row that the server unfiled is filed locally: its parent, and that parent's tune. */
interface LocalFiling {
  parentId: string
  tuneId: string
}

/** The local filing of a row of `edge.child`, given the row as stored here. */
async function filingOf(
  db: CrosstuneDb,
  edge: CascadeEdge,
  local: object,
): Promise<LocalFiling | null> {
  const parentId = stringField(local, edge.column)
  if (parentId === null) return null
  const tuneId = await localTuneIdOf(db, edge.parent, parentId)
  return tuneId === null ? null : { parentId, tuneId }
}

/**
 * Keep a row the server returned unfiled filed as it is here, for the held tune in `filing`:
 * the row to store, and the kept row that drops it to the server's state if the hold is released
 * without a revival. Call from a pull or a push result that returns such a row.
 */
export function keepFiled(
  table: string,
  row: LocalRow,
  filing: LocalFiling,
): { row: LocalRow; kept: KeptRow } {
  const edge = unfileEdgeOf(table)
  if (edge === undefined) {
    throw new Error(`Expected a table a tune delete unfiles, got ${table}`)
  }
  return {
    row: { ...row, [edge.column]: filing.parentId } as LocalRow,
    kept: { table: edge.child, id: row.id, kept_updated_at: row.updated_at, pulled: row },
  }
}

/** Whether `entry` is the musician's own queued upsert, newer than `pulledUpdatedAt` when one
 * is given. A revival's re-send never starts another revival. */
function isRevivingUpsert(entry: OutboxEntry | undefined, pulledUpdatedAt?: string): boolean {
  return (
    entry !== undefined &&
    entry.op === 'upsert' &&
    entry.resend !== true &&
    (pulledUpdatedAt === undefined || compareTimestamps(entry.updated_at, pulledUpdatedAt) > 0)
  )
}

/**
 * The newest queued upsert, of the tune or of one of its user tunes, that can bring each tune
 * back, by tune id. Reads only the user tunes those upserts name.
 */
async function revivingUpsertStamps(
  db: CrosstuneDb,
  pending: ReadonlyMap<string, OutboxEntry>,
): Promise<Map<string, string>> {
  const stamps = new Map<string, string>()
  const note = (tuneId: string, stamp: string) => {
    const newest = stamps.get(tuneId)
    if (newest === undefined || compareTimestamps(stamp, newest) > 0) stamps.set(tuneId, stamp)
  }
  const userTuneEdits: OutboxEntry[] = []
  for (const entry of pending.values()) {
    if (!isRevivingUpsert(entry)) continue
    if (entry.table === 'tunes') note(entry.row_id, entry.updated_at)
    else if (entry.table === 'user_tunes') userTuneEdits.push(entry)
  }
  if (userTuneEdits.length > 0) {
    const userTunes = await db.user_tunes.bulkGet(userTuneEdits.map((entry) => entry.row_id))
    for (const [i, userTune] of userTunes.entries()) {
      if (userTune !== undefined) note(userTune.tune_id, userTuneEdits[i]!.updated_at)
    }
  }
  return stamps
}

/** Whether `stamps` holds an upsert that brings the tune back, newer than `deletedAt` when one
 * is given. */
function hasRevivingUpsert(
  stamps: ReadonlyMap<string, string>,
  tuneId: string,
  deletedAt?: string,
): boolean {
  const newest = stamps.get(tuneId)
  return (
    newest !== undefined && (deletedAt === undefined || compareTimestamps(newest, deletedAt) > 0)
  )
}

/**
 * The revival holds while one pull page applies: the holds stored before it, the tunes held,
 * the holds the page released, and the rows it kept for each held tune instead of storing them.
 */
export interface PullHolds {
  stored: RevivalHold[]
  held: Set<string>
  released: Set<string>
  kept: Map<string, KeptRow[]>
}

/**
 * Find the tunes a pull page must keep live: those already held, plus each tune whose pulled
 * tombstone is older than a queued upsert of the tune or of one of its user tunes. That upsert
 * brings the tune back on the server, so the dependents the delete removed must survive until
 * the client sends them again. A held tune whose pulled tombstone is newer than every such
 * upsert is released: no queued edit can bring it back. Call inside the pull page's
 * transaction, with its outbox.
 */
export async function pullHoldsForPage(
  db: CrosstuneDb,
  rows: PullRow[],
  pending: ReadonlyMap<string, OutboxEntry>,
): Promise<PullHolds> {
  const stored = await readRevivalHolds(db)
  const held = new Set(stored.map((hold) => hold.tune_id))
  const released = new Set<string>()
  const tombstones = rows.filter((pulled) => pulled.table === 'tunes' && !isLiveRow(pulled.row))
  const stamps = tombstones.length > 0 ? await revivingUpsertStamps(db, pending) : new Map()
  for (const { row } of tombstones) {
    if (hasRevivingUpsert(stamps, row.id, row.updated_at)) {
      held.add(row.id)
      released.delete(row.id)
    } else if (held.delete(row.id)) {
      released.add(row.id)
    }
  }
  return { stored, held, released, kept: new Map() }
}

/**
 * Whether `rowKeptForRevival` must read the database to judge a pulled row. Ask first, and await
 * that function only for a row that needs it: a browser commits a transaction early when many
 * awaits pass with no database request, so a large page would fail.
 */
export function readsForRevival(holds: PullHolds, { table, row }: PullRow): boolean {
  if (holds.held.size === 0) return false
  const unfileEdge = unfileEdgeOf(table)
  if (unfileEdge !== undefined) return isUnfiled(unfileEdge, row)
  if (isLiveRow(row)) return false
  return table === 'tunes' ? holds.held.has(row.id) : KEPT_EDGES.has(table)
}

/**
 * The row a pull stores for `pulled` while `holds.held` tunes wait to come back, or null to
 * skip it. A held tune keeps its tune, user tunes, links, and list entries live, and its
 * live recordings stay filed under it, unless the pulled row is newer (see
 * `isUnfiledByNewerWrite`). A scan's or a recording's tombstone applies, since a revival never
 * brings those back. Each row kept this way joins `holds.kept`. Call inside the pull page's
 * transaction, only for a row `readsForRevival` picks.
 */
export async function rowKeptForRevival(
  db: CrosstuneDb,
  holds: PullHolds,
  pulled: PullRow,
  row: LocalRow,
): Promise<LocalRow | null> {
  const unfileEdge = unfileEdgeOf(pulled.table)
  if (unfileEdge !== undefined) {
    const local = await rowsTable(db, unfileEdge.child).get(row.id)
    if (local === undefined || isUnfiledByNewerWrite(unfileEdge, row, local)) return row
    const filing = await filingOf(db, unfileEdge, local)
    if (filing === null || !holds.held.has(filing.tuneId)) return row
    const filed = keepFiled(pulled.table, row, filing)
    addKeptRow(holds.kept, filing.tuneId, filed.kept)
    return filed.row
  }
  const tuneId = await localTuneIdOf(db, pulled.table, row.id)
  if (tuneId === null || !holds.held.has(tuneId)) return row
  const table = pulled.table as SyncTableName
  const local = await rowsTable(db, table).get(row.id)
  if (local !== undefined) {
    addKeptRow(holds.kept, tuneId, {
      table,
      id: row.id,
      kept_updated_at: local.updated_at,
      pulled: row,
    })
  }
  return null
}

/**
 * Store the server's row for each row kept for `holds`, unless a newer pulled or local write
 * replaced the kept copy since, such as another device that brought the tune back first, or a
 * row kept filed was filed elsewhere. Call when the holds are released without a revival.
 */
async function dropKeptRows(db: CrosstuneDb, holds: readonly RevivalHold[]): Promise<void> {
  for (const hold of holds) {
    for (const kept of hold.kept_rows) {
      const rows = rowsTable(db, kept.table) as Table<LocalRow, string>
      const local = await rows.get(kept.id)
      if (local === undefined || compareTimestamps(local.updated_at, kept.kept_updated_at) !== 0) {
        continue
      }
      const unfileEdge = unfileEdgeOf(kept.table)
      if (
        unfileEdge !== undefined &&
        (await filingOf(db, unfileEdge, local))?.tuneId !== hold.tune_id
      ) {
        continue
      }
      await rows.put(kept.pulled)
    }
  }
}

/**
 * Finish the holds after a pull page's rows are stored. A hold lives only while a reviving edit
 * waits: a held tune with no queued upsert of the tune or of its user tunes left in `pending`
 * is released, as is one the page released. A released tune's kept rows drop to the server's
 * state. Writes the holds to `meta` only when they changed. Call inside the pull page's
 * transaction, with its outbox as the page left it.
 */
export async function storePullHolds(
  db: CrosstuneDb,
  holds: PullHolds,
  pending: ReadonlyMap<string, OutboxEntry>,
): Promise<void> {
  const { stored, held, released, kept } = holds
  if (held.size > 0) {
    // Read again rather than reused from the page's start: the page superseded entries since.
    const stamps = await revivingUpsertStamps(db, pending)
    for (const tuneId of held) {
      if (!hasRevivingUpsert(stamps, tuneId)) {
        held.delete(tuneId)
        released.add(tuneId)
      }
    }
  }
  const heldChanged = held.size !== stored.length || stored.some((hold) => !held.has(hold.tune_id))
  if (!heldChanged && kept.size === 0 && released.size === 0) return
  const merged = withKeptRows(withHolds(stored, [...held, ...released]), kept)
  await dropKeptRows(
    db,
    merged.filter((hold) => released.has(hold.tune_id)),
  )
  await writeRevivalHolds(
    db,
    merged.filter((hold) => held.has(hold.tune_id)),
  )
}

/**
 * Queue an upsert of each live row below `table`'s row `id` that a tune delete removes or
 * unfiles, stamped `revivedAt` or, through `putRow`, 1 ms past the row's own stamp when that is
 * not earlier, in the order the cascade edges list their child tables, a row's own children
 * right after it, rows of one table by id, each marked as a re-send. A row with the musician's
 * own queued change keeps it, unless its key is in `answered`, a change the server already
 * answered in this push, and its children are still sent again. A row whose key is in
 * `unfiledByNewerWrite` is left out, even with an earlier re-send queued. Scans are left out: the
 * server never brings them back with a revived tune. Returns how many rows it queued.
 */
async function resendDependents(
  db: CrosstuneDb,
  table: SyncTableName,
  id: string,
  revivedAt: string,
  answered: ReadonlySet<string>,
  unfiledByNewerWrite: ReadonlySet<string>,
): Promise<number> {
  let queued = 0
  for (const edge of CASCADE_EDGES) {
    if (edge.parent !== table || edge.child === 'scans') continue
    const rows = rowsTable(db, edge.child) as Table<LocalRow, string>
    const children = (await rows.where(edge.column).equals(id).toArray())
      .filter((row) => !row.deleted_at)
      .sort((a, b) => compareIds(a.id, b.id))
    if (children.length === 0) continue
    const queuedChanges = await db.outbox
      .where('[table+row_id]')
      .anyOf(children.map((child) => [edge.child, child.id]))
      .toArray()
    const queuedByRow = new Map(queuedChanges.map((entry) => [entry.row_id, entry]))
    for (const child of children) {
      const key = rowKey(edge.child, child.id)
      if (unfiledByNewerWrite.has(key)) continue
      const queuedChange = queuedByRow.get(child.id)
      // The musician's own queued change goes out as it is, with its own stamp and reported if
      // refused, so a later and newer delete still wins over it. Only a row with no change of
      // its own, or only an earlier re-send, is sent again.
      if (queuedChange === undefined || queuedChange.resend === true || answered.has(key)) {
        await putRow<SyncTableName>(
          db,
          edge.child,
          { ...child, updated_at: revivedAt },
          { resend: true },
        )
        queued++
      }
      // An unfiled row keeps its own dependents, so only a deleted one's are sent again.
      if (edge.action === 'delete' && hasDependents(edge.child)) {
        queued += await resendDependents(
          db,
          edge.child,
          child.id,
          revivedAt,
          answered,
          unfiledByNewerWrite,
        )
      }
    }
  }
  return queued
}

type TuneChangeResult = Extract<ChangeResult, { table: 'tunes' }>

/**
 * Why a push may delete a tune locally once no edit of the musician's can bring it back:
 * `refused`, the server refused it and no later result brought it back; `resend-refused`, a
 * re-sent user tune came back stale, so the tune is deleted again on the server, held or not.
 */
type TuneRefusal = 'none' | 'refused' | 'resend-refused'

/** What one push, across its batches, has done for one tune. */
interface PushedTune {
  /** Queued again to come back from a user tune edit, which happens at most once per push. */
  requeued: boolean
  /** The row keys of the user tune entries held back from the push until the tune's result,
   * so the tune goes first even when a batch limit splits them. */
  heldBack: Set<string>
  refusal: TuneRefusal
}

/** What one push, across its batches, has done to bring back tunes, by tune id. */
export type RevivalPushState = Map<string, PushedTune>

export function newRevivalPushState(): RevivalPushState {
  return new Map()
}

function pushedTune(push: RevivalPushState, tuneId: string): PushedTune {
  let tune = push.get(tuneId)
  if (tune === undefined) {
    tune = { requeued: false, heldBack: new Set(), refusal: 'none' }
    push.set(tuneId, tune)
  }
  return tune
}

/** The row keys of the user tune entries `push` holds back from the push's next batches. */
export function heldBackRows(push: RevivalPushState): Set<string> {
  return new Set([...push.values()].flatMap((tune) => [...tune.heldBack]))
}

/**
 * Whether a tune result leaves the tune live on the server: applied without a deleted row, or
 * stale with a live row, such as when another device brought it back first.
 */
function isTuneBack(result: TuneChangeResult): boolean {
  const live = result.row != null && isLiveRow(result.row)
  if (result.status === 'stale') return live
  return result.status === 'applied' && (result.row == null || live)
}

/** Whether a tune result says the tune stays deleted on the server. */
function isTuneRefused(result: TuneChangeResult): boolean {
  return result.status === 'invalid' || (result.row != null && !isLiveRow(result.row))
}

type StaleOverDeletedTune = TuneChangeResult & { row: NonNullable<TuneChangeResult['row']> }

/** Whether the server refused a tune's change as older than the tune's delete. */
function isStaleOverDeletedTune(result: TuneChangeResult): result is StaleOverDeletedTune {
  return result.status === 'stale' && result.row != null && !isLiveRow(result.row)
}

/** A row the results return unfiled while the local copy is filed under a tune. */
interface UnfiledRow {
  table: string
  id: string
  filing: LocalFiling
}

/** The rows a push's results return unfiled while the local copy is filed under a tune. */
interface UnfiledResults {
  /** Those that keep their local filing while the tune is held or comes back, by row key. */
  keepingFiling: Map<string, UnfiledRow>
  /** The keys of those a newer write unfiled, which lose their local filing. */
  byNewerWrite: Set<string>
}

/** What acting on a push's revival signals did before the results settle. */
export interface RevivalPushOutcome {
  /** Keys of the results whose queued entries stay queued instead of settling. */
  keepQueued: Set<string>
  /** Whether it queued changes or released held-back entries that the push must still send. */
  moreToSend: boolean
  /** The rows the server returned unfiled from a held tune, and no newer than the local ones, by
   * row key, with where they are filed here: the stored result keeps the filing, as a pull keeps
   * it. */
  keepFiled: Map<string, LocalFiling>
}

/**
 * Find the rows these results return unfiled while the local copy is filed under a tune. Call
 * before any result applies, since the order of results is not fixed.
 */
async function unfiledRows(
  db: CrosstuneDb,
  results: readonly ChangeResult[],
): Promise<UnfiledResults> {
  const unfiled: UnfiledResults = { keepingFiling: new Map(), byNewerWrite: new Set() }
  const byTable = new Map<string, LocalRow[]>()
  for (const result of results) {
    const edge = unfileEdgeOf(result.table)
    if (edge === undefined || result.row == null || !isUnfiled(edge, result.row)) continue
    byTable.set(result.table, [...(byTable.get(result.table) ?? []), result.row as LocalRow])
  }
  for (const [table, rows] of byTable) {
    const edge = unfileEdgeOf(table)!
    const locals = await rowsTable(db, edge.child).bulkGet(rows.map((row) => row.id))
    for (const [i, row] of rows.entries()) {
      const local = locals[i]
      const parentId = local === undefined ? null : stringField(local, edge.column)
      if (local === undefined || parentId === null) continue
      // Awaited only for a parent that needs a read, as `readsForRevival` explains.
      const tuneId =
        edge.parent === 'tunes' ? parentId : await localTuneIdOf(db, edge.parent, parentId)
      if (tuneId === null) continue
      const filing: LocalFiling = { parentId, tuneId }
      const key = rowKey(table, row.id)
      if (isUnfiledByNewerWrite(edge, row, local)) unfiled.byNewerWrite.add(key)
      else unfiled.keepingFiling.set(key, { table, id: row.id, filing })
    }
  }
  return unfiled
}

/** The keys of `rows` whose queued change is still the one `sent` carried: the server already
 * answered it. */
async function stillSent(
  db: CrosstuneDb,
  rows: readonly UnfiledRow[],
  sent: readonly OutboxEntry[],
): Promise<Set<string>> {
  if (rows.length === 0) return new Set()
  const sentBySeq = new Map(sent.map((entry) => [entry.seq, entry]))
  const queued = await db.outbox
    .where('[table+row_id]')
    .anyOf(rows.map((row) => [row.table, row.id]))
    .toArray()
  return new Set(
    queued
      .filter((entry) => sentBySeq.get(entry.seq)?.updated_at === entry.updated_at)
      .map((entry) => rowKey(entry.table, entry.row_id)),
  )
}

/**
 * The time a tune came back at: its result row's `updated_at`, or else the tune change that was
 * sent, never a newer edit queued while the push was in flight. Re-sends carry it instead of the
 * current time, so a newer tune delete from a third device wins in either push order and edits
 * made after the revival are not overwritten.
 */
function revivalStamp(result: TuneChangeResult, sent: readonly OutboxEntry[]): string {
  if (result.row != null) return result.row.updated_at
  const change = sent.find((entry) => entry.table === 'tunes' && entry.row_id === result.id)
  if (change === undefined) {
    throw new Error(`Expected a sent change for tune ${result.id} to match its result, found none`)
  }
  return change.updated_at
}

/** Whether these results can leave a tune held: one is held already, or a tune result or a
 * user tune result naming a tune it can bring back can add a hold. */
function canHold(stored: readonly RevivalHold[], results: readonly ChangeResult[]): boolean {
  return (
    stored.length > 0 ||
    results.some(
      (result) =>
        result.table === 'tunes' ||
        (result.table === 'user_tunes' && typeof result.revivable_tune_id === 'string'),
    )
  )
}

/**
 * Act on the revival signals in a push's results, before they settle: send again the rows of a
 * tune the server brought back, and queue the local tune for a user tune edit that can bring it
 * back unless the same results already answered for the tune. A tune is queued again at most
 * once per push, so `moreToSend` reports only progress. Runs whether or not the queued change
 * for the row changed while the push was in flight. Call inside the push results' transaction,
 * then `settleRevivalHolds` once the results are stored.
 */
export async function applyRevivalResults(
  db: CrosstuneDb,
  sent: readonly OutboxEntry[],
  results: readonly ChangeResult[],
  push: RevivalPushState,
): Promise<RevivalPushOutcome> {
  const keepQueued = new Set<string>()
  let moreToSend = false
  const stored = await readRevivalHolds(db)
  const held = new Set(stored.map((hold) => hold.tune_id))
  const { keepingFiling, byNewerWrite } = await unfiledRows(
    db,
    canHold(stored, results) ? results : [],
  )
  const tuneResults = new Map<string, TuneChangeResult>()
  for (const result of results) {
    if (result.table !== 'tunes') continue
    tuneResults.set(result.id, result)
    if (isTuneRefused(result)) {
      const tune = pushedTune(push, result.id)
      if (tune.refusal === 'none') tune.refusal = 'refused'
    } else if (isTuneBack(result)) {
      const tune = push.get(result.id)
      if (tune?.refusal === 'refused') tune.refusal = 'none'
    }
    const tune = push.get(result.id)
    if (tune !== undefined && tune.heldBack.size > 0) {
      tune.heldBack = new Set()
      moreToSend = true
    }
  }
  const revived = new Set<string>()
  const added = new Set<string>()
  for (const result of tuneResults.values()) {
    if (!isTuneBack(result) || (result.revived !== true && !held.has(result.id))) continue
    const local = await db.tunes.get(result.id)
    if (local !== undefined && !local.deleted_at) {
      const revivedAt = revivalStamp(result, sent)
      // A row this push unfiled from the tune goes again even with its own entry queued: the
      // server already answered that entry.
      const refile = [...keepingFiling].filter(([, row]) => row.filing.tuneId === result.id)
      for (const [key] of refile) keepingFiling.delete(key)
      const answered = await stillSent(
        db,
        refile.map(([, row]) => row),
        sent,
      )
      const queued = await resendDependents(
        db,
        'tunes',
        result.id,
        revivedAt,
        answered,
        byNewerWrite,
      )
      if (queued > 0) moreToSend = true
    }
    revived.add(result.id)
  }
  const revivingNow = new Set<string>()
  for (const result of tuneResults.values()) {
    // Checked before the await, as `readsForRevival` explains.
    if (!isStaleOverDeletedTune(result) || push.get(result.id)?.requeued === true) continue
    if (await reviveForQueuedUserTuneEdit(db, result, push)) {
      revivingNow.add(result.id)
      added.add(result.id)
      keepQueued.add(rowKey('tunes', result.id))
      moreToSend = true
    }
  }
  for (const result of results) {
    if (
      result.table !== 'user_tunes' ||
      result.status !== 'stale' ||
      typeof result.revivable_tune_id !== 'string'
    ) {
      continue
    }
    const tuneId = result.revivable_tune_id
    const tuneResult = tuneResults.get(tuneId)
    if (revivingNow.has(tuneId)) {
      keepQueued.add(rowKey(result.table, result.id))
      continue
    }
    if (tuneResult !== undefined) {
      // The tune went in the same push: back, the edit goes out again with it; refused, the
      // tune cannot come back and the edit settles as stale.
      if (isTuneBack(tuneResult)) keepQueued.add(rowKey(result.table, result.id))
      continue
    }
    if ((await pendingFor(db, 'user_tunes', result.id))?.resend === true) {
      pushedTune(push, tuneId).refusal = 'resend-refused'
      continue
    }
    const tune = await db.tunes.get(tuneId)
    if (tune === undefined || tune.deleted_at) continue
    const key = rowKey(result.table, result.id)
    const pushed = pushedTune(push, tuneId)
    // Queued again and answered earlier in this push without coming back: the edit settles.
    if (pushed.requeued && pushed.heldBack.size === 0) continue
    if (!pushed.requeued) {
      const edit = await pendingFor(db, 'user_tunes', result.id)
      const editedAt = edit?.updated_at ?? (await db.user_tunes.get(result.id))?.updated_at
      if (editedAt === undefined) {
        throw new Error(`Expected user tune ${result.id} to be stored locally, got no row`)
      }
      await queueTuneBringBack(db, tune, editedAt)
      pushed.requeued = true
      moreToSend = true
      added.add(tuneId)
    }
    pushed.heldBack.add(key)
    keepQueued.add(key)
  }
  const next = withHolds(withoutHolds(stored, revived), added)
  if (next !== stored) await writeRevivalHolds(db, next)
  const heldNow = new Set(next.map((hold) => hold.tune_id))
  const keepFiled = new Map(
    [...keepingFiling]
      .filter(([, row]) => heldNow.has(row.filing.tuneId))
      .map(([key, row]) => [key, row.filing]),
  )
  return { keepQueued, moreToSend, keepFiled }
}

/**
 * Queue the local tune to bring it back from a user tune edit, stamped with that edit's time,
 * never the current time: a tune delete from another device newer than the edit then still
 * wins, whichever push reaches the server first. A newer queued edit of the tune's own already
 * brings it back and stays as it is.
 */
async function queueTuneBringBack(
  db: CrosstuneDb,
  tune: LocalRows['tunes'],
  editedAt: string,
): Promise<void> {
  const own = await pendingFor(db, 'tunes', tune.id)
  if (
    own !== undefined &&
    isRevivingUpsert(own) &&
    compareTimestamps(own.updated_at, editedAt) >= 0
  ) {
    return
  }
  await putRow(db, 'tunes', { ...tune, updated_at: editedAt })
}

/**
 * Queue the tune again, stamped with the user tune edit's time, when its own older edit came
 * back `stale` with the server's tombstone while a user tune edit newer than that delete is
 * still queued: that edit makes the server name the tune as one this device can bring back,
 * whichever batch of the push it goes in. Runs before the stale result settles, so the local
 * tune is still the copy from before the push, and its tombstone is never stored. Holds back
 * the tune's queued user tune edits until the tune's next result, so the tune goes first.
 * Returns whether it queued the tune.
 */
async function reviveForQueuedUserTuneEdit(
  db: CrosstuneDb,
  result: StaleOverDeletedTune,
  push: RevivalPushState,
): Promise<boolean> {
  const tune = await db.tunes.get(result.id)
  if (tune === undefined || tune.deleted_at) return false
  const userTuneIds = await db.user_tunes.where('tune_id').equals(result.id).primaryKeys()
  const edits: OutboxEntry[] = []
  for (const id of userTuneIds) {
    const entry = await pendingFor(db, 'user_tunes', id)
    if (entry !== undefined && isRevivingUpsert(entry, result.row.updated_at)) edits.push(entry)
  }
  if (edits.length === 0) return false
  // The newest qualifying edit is the one the server will name the tune for.
  const editedAt = edits
    .map((entry) => entry.updated_at)
    .reduce((newest, stamp) => (compareTimestamps(stamp, newest) > 0 ? stamp : newest))
  await queueTuneBringBack(db, tune, editedAt)
  const pushed = pushedTune(push, result.id)
  pushed.requeued = true
  if (pushed.refusal === 'refused') pushed.refusal = 'none'
  pushed.heldBack = new Set(edits.map((entry) => rowKey(entry.table, entry.row_id)))
  return true
}

/** Remove the queued re-sends of a tune's rows, which would file them under a tune the server
 * keeps deleted. */
async function dropResends(
  db: CrosstuneDb,
  tuneId: string,
  pending: ReadonlyMap<string, OutboxEntry>,
): Promise<void> {
  for (const entry of pending.values()) {
    // A tune's own entry is never a re-send of one of its rows.
    if (entry.resend !== true || entry.seq === undefined || entry.table === 'tunes') continue
    if ((await localTuneIdOf(db, entry.table, entry.row_id)) === tuneId) {
      await db.outbox.delete(entry.seq)
    }
  }
}

/** Whether a push result leaves the row live on the server: a kept copy it confirms. */
function confirmsRow(result: ChangeResult): boolean {
  const row = result.row
  return result.status === 'applied' || (row != null && isLiveRow(row))
}

/**
 * Finish the holds once a push's results are stored. A row a result confirms is no longer a
 * kept copy, but a row `newlyKept` holds, by tune, is kept although its own result confirms it.
 * A held tune with no queued upsert of the tune or of its user tunes left is released: refused
 * by the server in this push, the tune and its kept dependents are deleted and its recordings
 * unfiled locally at `at`, queuing nothing; otherwise, such as when another device brought it
 * back first, its unconfirmed kept rows drop to the server's state. Call inside the push
 * results' transaction, after their entries settle.
 */
export async function settleRevivalHolds(
  db: CrosstuneDb,
  results: readonly ChangeResult[],
  at: string,
  push: RevivalPushState,
  newlyKept: ReadonlyMap<string, readonly KeptRow[]> = new Map(),
): Promise<void> {
  const stored = await readRevivalHolds(db)
  const resendRefused = [...push]
    .filter(([, tune]) => tune.refusal === 'resend-refused')
    .map(([tuneId]) => tuneId)
  if (stored.length === 0 && resendRefused.length === 0) return
  const confirmed = new Set<string>()
  for (const result of results.filter(confirmsRow)) {
    confirmed.add(rowKey(result.table, result.id))
    if (result.table !== 'user_tunes') continue
    // The server stores a user tune only under a live tune, so the tune is confirmed too.
    const row = result.row
    const tuneId =
      row != null ? stringField(row, 'tune_id') : (await db.user_tunes.get(result.id))?.tune_id
    if (tuneId != null) confirmed.add(rowKey('tunes', tuneId))
  }
  let changed = newlyKept.size > 0
  const unconfirmed = stored.map((hold) => {
    const left = hold.kept_rows.filter((row) => !confirmed.has(rowKey(row.table, row.id)))
    if (left.length === hold.kept_rows.length) return hold
    changed = true
    return { tune_id: hold.tune_id, kept_rows: left }
  })
  let holds = withKeptRows(unconfirmed, newlyKept)

  const stamps = await revivingUpsertStamps(db, await pendingByRow(db, ['tunes', 'user_tunes']))
  let pending: Map<string, OutboxEntry> | undefined
  let ownChanges: Set<string> | undefined
  const refused = new Set<string>()
  const released = new Set<string>()
  for (const tuneId of new Set([...stored.map((hold) => hold.tune_id), ...resendRefused])) {
    if (hasRevivingUpsert(stamps, tuneId)) continue
    if ((push.get(tuneId)?.refusal ?? 'none') === 'none') {
      released.add(tuneId)
      continue
    }
    // The server keeps the tune deleted and no later pull may bring its tombstone, since a
    // pull can have skipped it: the device deletes it as the server did, queuing nothing.
    pending ??= await pendingByRow(db)
    ownChanges ??= new Set(
      [...pending.values()]
        .filter((entry) => entry.resend !== true)
        .map((entry) => rowKey(entry.table, entry.row_id)),
    )
    await dropResends(db, tuneId, pending)
    await tombstone(db, 'tunes', tuneId, at, { enqueueDelete: false })
    // A row with the musician's own queued change keeps it: its push result settles it.
    await deleteDependentsLocally(db, 'tunes', tuneId, at, ownChanges)
    refused.add(tuneId)
  }
  holds = withoutHolds(holds, refused)
  await dropKeptRows(
    db,
    holds.filter((hold) => released.has(hold.tune_id)),
  )
  holds = withoutHolds(holds, released)
  if (changed || holds !== unconfirmed) await writeRevivalHolds(db, holds)
}
