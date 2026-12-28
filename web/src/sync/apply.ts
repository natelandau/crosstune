import type { Table } from 'dexie'
import type { ChangeResult, EventRow, PullRow } from '../api/types'
import {
  getLocalOnlyRows,
  addLocalOnlyRows,
  releaseLocalOnlyRows,
  setAITurnedOff,
  setEventsCursor,
  setPullCursor,
} from '../db/meta'
import { isFirstPullPending, markFirstPull } from '../db/firstPull'
import { dependentRecordingId, dropAnswers, pendingByRow } from '../db/outbox'
import { eventTables, rowsTable, syncTables, type CrosstuneDb } from '../db/schema'
import {
  AI_ANSWERS,
  isAIAllowed,
  isEventTable,
  isFileTable,
  isSyncTable,
  rowKey,
  stripOwnership,
  type AIPermission,
  type LocalRow,
  type LocalUserSettings,
  type OutboxEntry,
  type RowRef,
  type StoredTableName,
  type SyncTableName,
  type TableName,
} from '../db/types'
import { MISSING_RECORDING_REASON, PREMIUM_REQUIRED_REASON } from './errors'
import {
  applyRevivalResults,
  keepFiled,
  newRevivalPushState,
  type RevivalPushState,
  pullHoldsForPage,
  readsForRevival,
  rowKeptForRevival,
  settleRevivalHolds,
  storePullHolds,
} from './revival'
import { addKeptRow, type KeptRow } from './revivalHolds'
import { compareTimestamps } from './timestamps'

/** A push the server refused, so the local edit will never reach it. */
export interface InvalidChange {
  table: TableName
  id: string
  reason: string | null
}

function toLocalRow(row: object): LocalRow {
  return stripOwnership(row) as LocalRow
}

const ISO_DATE_TIME = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$/

/** Whether a stored value is the one a push sent, with timestamps compared by instant. */
function sameValue(sent: unknown, stored: unknown): boolean {
  if (typeof sent === 'string' && typeof stored === 'string') {
    if (sent === stored) return true
    return ISO_DATE_TIME.test(sent) && ISO_DATE_TIME.test(stored)
      ? compareTimestamps(sent, stored) === 0
      : false
  }
  if (Array.isArray(sent) || Array.isArray(stored)) {
    return (
      Array.isArray(sent) &&
      Array.isArray(stored) &&
      sent.length === stored.length &&
      sent.every((item, i) => sameValue(item, stored[i]))
    )
  }
  if (typeof sent === 'object' && sent !== null && typeof stored === 'object' && stored !== null) {
    const keys = new Set([...Object.keys(sent), ...Object.keys(stored)])
    return [...keys].every((key) =>
      sameValue((sent as Record<string, unknown>)[key], (stored as Record<string, unknown>)[key]),
    )
  }
  return sent === stored
}

/**
 * Whether the server stored an upsert exactly as sent, so the row it answers with holds nothing
 * this device has not seen. Only then may the device claim the row's new `server_seq` while a
 * later write of the row is still queued.
 */
function storedAsSent(
  entry: OutboxEntry,
  result: ChangeResult,
): result is ChangeResult & {
  row: Record<string, unknown>
} {
  if (result.status !== 'applied' || !result.row || entry.op !== 'upsert' || !entry.data) {
    return false
  }
  const row = result.row as Record<string, unknown>
  return (
    sameValue(entry.updated_at, row.updated_at) &&
    Object.entries(entry.data).every(([key, value]) => sameValue(value, row[key]))
  )
}

/** The store a row of the given table lands in. */
function storeFor(db: CrosstuneDb, table: StoredTableName): Table<object, string> {
  if (table === 'entitlements') return db.entitlements
  return isSyncTable(table) ? rowsTable(db, table) : db[table]
}

/** Forget that AI was turned off on this device once a stored row holds a yes, from any device. */
async function clearAITurnedOffAfterYes(
  db: CrosstuneDb,
  stores: ReadonlyMap<TableName, readonly object[]>,
): Promise<void> {
  const rows = (stores.get('user_settings') ?? []) as readonly LocalUserSettings[]
  const holdsYes = rows.some((row) => isAIAllowed(row, 'photos') || isAIAllowed(row, 'text'))
  if (holdsYes) await setAITurnedOff(db, false)
}

/** The AI answers that a queued settings change turns off. */
function queuedNos({ table, data, answered_at }: OutboxEntry): AIPermission[] {
  if (table !== 'user_settings') return []
  return AI_ANSWERS.filter((answer) => answered_at?.[answer] && data?.[answer] === false)
}

/**
 * Whether a settings row from the server is an older version than the live local one. Another tab
 * can store a newer row before this one stores its page or push result. A local row that never came
 * from the server has `server_seq` 0, so no row is older.
 */
async function isOlderSettingsRow(
  db: CrosstuneDb,
  server: Pick<LocalUserSettings, 'id' | 'server_seq'>,
): Promise<boolean> {
  const stored = await db.user_settings.get(server.id)
  return !!stored && !stored.deleted_at && server.server_seq < stored.server_seq
}

/**
 * Give the stored settings row the AI answers of a row from the server, while a queued change keeps
 * the rest of it. A no from another device must stop AI here at once, not after the next push. A
 * queued no stays. A queued yes stays over the server's no only when `isNoKnown` says that this
 * device had that no already, as the person did not know any other. The answers and the
 * `server_seq` change together: the server takes a yes from a device whose `server_seq` covers its
 * latest no. Call it only with a row that `isOlderSettingsRow` lets through.
 */
async function storeServerAnswers(
  db: CrosstuneDb,
  server: LocalUserSettings,
  queued: OutboxEntry,
  isNoKnown: boolean,
): Promise<void> {
  const waiting = AI_ANSWERS.filter((answer) => queued.answered_at?.[answer])
  const kept = isNoKnown ? waiting : queuedNos(queued)
  const taken = AI_ANSWERS.filter((answer) => answer in server && !kept.includes(answer))
  await db.user_settings
    .where('id')
    .equals(server.id)
    .modify((row) => {
      for (const answer of taken) row[answer] = server[answer]
      row.server_seq = server.server_seq
      // The next write is stamped after this time. The server refuses a yes older than its row, which
      // a device with its clock ahead can have written.
      if (compareTimestamps(server.updated_at, row.updated_at) > 0) {
        row.updated_at = server.updated_at
      }
    })
  await dropAnswers(db, queued, taken)
  if (taken.some((answer) => server[answer] === true)) await setAITurnedOff(db, false)
}

/** Whether the server refused a recording's or scan's upsert for the plan, which then waits in the
 * outbox. */
function isUpsertRefusedForPlan(entry: OutboxEntry, result: ChangeResult): boolean {
  return (
    result.status === 'invalid' &&
    result.reason === PREMIUM_REQUIRED_REASON &&
    isFileTable(entry.table) &&
    entry.op !== 'delete'
  )
}

/** Whether two `cascaded` lists name the same rows. For this in-flight check alone an absent
 * list and an empty one count as the same, since no write turns one into the other at the same
 * `updated_at`. */
function sameRefs(a: readonly RowRef[] = [], b: readonly RowRef[] = []): boolean {
  if (a.length !== b.length) return false
  const named = new Set(a.map((ref) => rowKey(ref.table, ref.id)))
  return b.every((ref) => named.has(rowKey(ref.table, ref.id)))
}

/** The recording a refused row waits on: one that names a recording the server lacks. */
function awaitedRecording(entry: OutboxEntry, result: ChangeResult): string | null {
  if (result.status !== 'invalid' || result.reason !== MISSING_RECORDING_REASON) return null
  return dependentRecordingId(entry)
}

/**
 * Store what the server answered for a sent batch. `keptLocal` lists the recordings and scans
 * it refused for the plan: their entries stay queued and uncounted, since the change is not
 * lost: room can open, and the device can judge Premium before the server's grant agrees. A row
 * refused because its recording is kept local stays queued the same way, to go out with it, and its
 * recording is listed in `keptLocal` too. Changes the results queue for a revived tune carry the
 * revival's time, and `moreToSend` reports them and released held-back entries, so the push sends
 * them before it stops. `revivalPush` carries what earlier batches of the same push did to bring
 * back tunes. `at` stamps the local deletes a refused revival leaves.
 */
export async function applyPushResults(
  db: CrosstuneDb,
  sent: OutboxEntry[],
  results: ChangeResult[],
  {
    at = new Date().toISOString(),
    revivalPush = newRevivalPushState(),
  }: { at?: string; revivalPush?: RevivalPushState } = {},
): Promise<{
  invalid: InvalidChange[]
  settled: number
  keptLocal: string[]
  moreToSend: boolean
}> {
  const invalid: InvalidChange[] = []
  const keptLocal: string[] = []
  let settled = 0
  let moreToSend = false
  const byKey = new Map(results.map((r) => [rowKey(r.table, r.id), r]))
  const tables = [...syncTables(db), ...eventTables(db), db.outbox, db.meta]
  await db.transaction('rw', tables, async () => {
    // Before the in-flight check below: a revival acts even when its entry changed.
    const revival = await applyRevivalResults(db, sent, results, revivalPush)
    moreToSend = revival.moreToSend
    // A row keeps its seq when re-queued, so the sent seqs find each row's current entry.
    const pending = await db.outbox.bulkGet(sent.map((entry) => entry.seq!))
    const stores = new Map<TableName, object[]>()
    const settledSeqs: number[] = []
    const rejectedEvents = new Map<TableName, string[]>()
    const released: string[] = []
    const waiting: { entry: OutboxEntry; result: ChangeResult; recordingId: string }[] = []
    const keptFiled = new Map<string, KeptRow[]>()
    // Rows whose push the server stored as sent while a later write of the row was queued.
    const seenVersions: { table: SyncTableName; id: string; serverSeq: number }[] = []

    function settle(entry: OutboxEntry, result: ChangeResult) {
      if (result.status === 'invalid') {
        if (isEventTable(entry.table)) {
          // A refused event is not stored for this user, so its local copy would only ever
          // count on this device. No edit of the musician's was lost, so it is not reported.
          const ids = rejectedEvents.get(entry.table) ?? []
          ids.push(entry.row_id)
          rejectedEvents.set(entry.table, ids)
        } else if (entry.op !== 'delete' && entry.resend !== true) {
          // The server refuses a delete only for a row it never stored, which is what a row
          // created and deleted between pushes looks like: nothing was lost on either side. A
          // refused re-send carried no edit of the musician's either.
          invalid.push({ table: entry.table, id: entry.row_id, reason: result.reason ?? null })
        }
      } else if (result.row) {
        const rows = stores.get(entry.table) ?? []
        const filing = revival.keepFiled.get(rowKey(entry.table, entry.row_id))
        if (filing === undefined) {
          rows.push(stripOwnership(result.row))
        } else {
          // Kept filed as a pull keeps it, and dropped to the server's row if the tune stays
          // deleted.
          const filed = keepFiled(entry.table, toLocalRow(result.row), filing)
          rows.push(filed.row)
          addKeptRow(keptFiled, filing.tuneId, filed.kept)
        }
        stores.set(entry.table, rows)
      }
      settledSeqs.push(entry.seq!)
      settled++
    }

    for (const [i, entry] of sent.entries()) {
      const key = rowKey(entry.table, entry.row_id)
      const result = byKey.get(key)
      if (!result || revival.keepQueued.has(key)) continue
      const current = pending[i]
      // A write queued after the batch left keeps its entry; the next push settles it. Refs
      // named after the batch left change the entry without moving its updated_at.
      const unchanged =
        current !== undefined &&
        current.seq === entry.seq &&
        current.updated_at === entry.updated_at &&
        sameRefs(current.cascaded, entry.cascaded)
      if (!unchanged) {
        // The queued write keeps its data, but it builds on the version this push stored, so
        // its own push may clear what that version holds. `storeServerAnswers` does it for settings.
        if (
          isSyncTable(entry.table) &&
          entry.table !== 'user_settings' &&
          storedAsSent(entry, result)
        ) {
          const serverSeq = result.row.server_seq
          if (typeof serverSeq === 'number') {
            seenVersions.push({ table: entry.table, id: entry.row_id, serverSeq })
          }
        }
        if (entry.table === 'user_settings' && current && result.status !== 'invalid') {
          // An answer given again since has another time, and still waits.
          const judged = AI_ANSWERS.filter(
            (answer) =>
              entry.answered_at?.[answer] !== undefined &&
              entry.answered_at[answer] === current.answered_at?.[answer],
          )
          await dropAnswers(db, current, judged)
          const queued = await db.outbox.get(entry.seq!)
          if (result.row && queued) {
            const server = toLocalRow(result.row) as LocalUserSettings
            const isNoKnown = result.table === 'user_settings' && result.saw_latest_row === true
            if (!(await isOlderSettingsRow(db, server))) {
              await storeServerAnswers(db, server, queued, isNoKnown)
            }
          }
        }
        continue
      }
      if (isUpsertRefusedForPlan(entry, result)) {
        keptLocal.push(entry.row_id)
        continue
      }
      const recordingId = awaitedRecording(entry, result)
      if (recordingId !== null) {
        // Judged once the whole batch is read, since its recording's result may come later.
        waiting.push({ entry, result, recordingId })
        continue
      }
      // No await for the other tables: a transaction ends during a long run of awaits that read nothing.
      if (
        result.table === 'user_settings' &&
        result.row &&
        (await isOlderSettingsRow(db, result.row))
      ) {
        settledSeqs.push(entry.seq!)
        settled++
        continue
      }
      if (isFileTable(entry.table)) released.push(entry.row_id)
      settle(entry, result)
    }

    const localOnly = await getLocalOnlyRows(db)
    for (const id of keptLocal) localOnly.add(id)
    for (const id of released) localOnly.delete(id)
    const keptFor = new Set<string>()
    for (const { entry, result, recordingId } of waiting) {
      if (localOnly.has(recordingId)) keptFor.add(recordingId)
      else settle(entry, result)
    }

    for (const [table, rows] of stores) await storeFor(db, table).bulkPut(rows)
    await clearAITurnedOffAfterYes(db, stores)
    for (const { table, id, serverSeq } of seenVersions) {
      const store = storeFor(db, table) as Table<{ server_seq: number }, string>
      const row = await store.get(id)
      if (row && row.server_seq < serverSeq) await store.update(id, { server_seq: serverSeq })
    }
    for (const [table, ids] of rejectedEvents) await storeFor(db, table).bulkDelete(ids)
    await db.outbox.bulkDelete(settledSeqs)
    await addLocalOnlyRows(db, keptLocal)
    await releaseLocalOnlyRows(db, released)
    for (const id of keptFor) if (!keptLocal.includes(id)) keptLocal.push(id)
    await settleRevivalHolds(db, results, at, revivalPush, keptFiled)
  })
  return { invalid, settled, keptLocal, moreToSend }
}

/**
 * Store one page of the main pull and advance the pull cursor past it, together. A pulled row
 * overwrites the local one unless a newer local write is queued for it. Even then, a settings row
 * gives its AI answers (see `storeServerAnswers`), and one that is older than the local row is left
 * out (see `isOlderSettingsRow`). A queued upsert it overwrites leaves the
 * outbox, since the pull carries what that upsert would have pushed, but not one that turns AI
 * off. A queued delete, or a queued upsert that names rows in `cascaded`, always stays queued for the
 * server to judge: it carries rows tombstoned locally that only the server's answer to it
 * restores. While a queued edit brings back a tune the pull deletes, the tune's rows stay live
 * (see `rowKeptForRevival`), and the hold is stored with the page, or released once no such
 * edit is left (see `storePullHolds`). `hasMore` says whether another page follows, which keeps
 * a device's first pull pending.
 */
export async function applyPullPage(
  db: CrosstuneDb,
  rows: PullRow[],
  nextSince: number,
  hasMore = false,
): Promise<void> {
  await db.transaction('rw', [...syncTables(db), db.entitlements, db.outbox, db.meta], async () => {
    const firstPullPending = await isFirstPullPending(db)
    const pending = await pendingByRow(db)
    const holds = await pullHoldsForPage(db, rows, pending)
    const stores = new Map<TableName, LocalRow[]>()
    const supersededSeqs: number[] = []
    const supersededHolds: string[] = []
    for (const pulled of rows) {
      if (pulled.table === 'user_settings' && (await isOlderSettingsRow(db, pulled.row))) continue
      const key = rowKey(pulled.table, pulled.row.id)
      const entry = pending.get(key)
      if (entry && compareTimestamps(entry.updated_at, pulled.row.updated_at) > 0) {
        // The one exception to a newer queued change, see `storeServerAnswers`.
        if (pulled.table === 'user_settings') {
          const server = toLocalRow(pulled.row) as LocalUserSettings
          const seenSeq = (await db.user_settings.get(server.id))?.server_seq ?? 0
          // A newer row can hold a second no, given after the one that this device knew.
          await storeServerAnswers(db, server, entry, server.server_seq <= seenSeq)
        }
        continue
      }
      const nos = entry ? queuedNos(entry) : []
      const local = toLocalRow({
        ...pulled.row,
        ...Object.fromEntries(nos.map((answer) => [answer, false])),
      })
      const row = readsForRevival(holds, pulled)
        ? await rowKeptForRevival(db, holds, pulled, local)
        : local
      if (row === null) continue
      const stored = stores.get(pulled.table) ?? []
      stored.push(row)
      stores.set(pulled.table, stored)
      if (entry && nos.length > 0) {
        // The server takes a no from an older push too, so it still has to go out.
        const others = AI_ANSWERS.filter((answer) => !nos.includes(answer))
        await dropAnswers(db, entry, others)
        continue
      }
      if (entry?.seq !== undefined && entry.op !== 'delete' && !entry.cascaded?.length) {
        supersededSeqs.push(entry.seq)
        if (isFileTable(pulled.table)) supersededHolds.push(row.id)
        pending.delete(key)
      }
    }
    for (const [table, stored] of stores) {
      // A table from a newer server has no store here; skipping it keeps the cursor moving.
      if (isSyncTable(table) || table === 'entitlements') await storeFor(db, table).bulkPut(stored)
    }
    await clearAITurnedOffAfterYes(db, stores)
    await db.outbox.bulkDelete(supersededSeqs)
    await releaseLocalOnlyRows(db, supersededHolds)
    await storePullHolds(db, holds, pending)
    await setPullCursor(db, nextSince)
    if (firstPullPending) await markFirstPull(db, { finished: !hasMore })
  })
}

/** Store one events page and advance the events cursor past it, together. */
export async function applyEventsPage(
  db: CrosstuneDb,
  rows: EventRow[],
  nextSince: number,
): Promise<void> {
  const stores = eventTables(db)
  await db.transaction('rw', [...stores, db.meta], async () => {
    const known = new Set(stores.map((store) => store.name))
    const pages = new Map<string, object[]>()
    for (const pulled of rows) {
      // A table from a newer server has no store here; skipping it keeps the cursor moving.
      if (!known.has(pulled.table)) continue
      const stored = pages.get(pulled.table) ?? []
      stored.push(stripOwnership(pulled.row))
      pages.set(pulled.table, stored)
    }
    for (const [table, stored] of pages) await db.table(table).bulkPut(stored)
    await setEventsCursor(db, nextSince)
  })
}
