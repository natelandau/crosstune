import Dexie, { type EntityTable, type Table, type Transaction } from 'dexie'
import { DATABASE_NAME_PREFIX } from './names'
import { META_PULL_CURSOR, META_SCAN_INVERT } from './meta'
import type { RecordingChunk, RecordingFile } from './recordings'
import type { ScanFile } from './scans'
import {
  TABLE_NAMES,
  type LocalEntitlement,
  type LocalList,
  type LocalListItem,
  type LocalPlace,
  type LocalPlayEvent,
  type LocalPracticeSession,
  type LocalRecording,
  type LocalRecordingLoop,
  type LocalRecordingLink,
  type LocalRows,
  type LocalScan,
  type LocalScanView,
  type LocalStatusChange,
  type LocalTune,
  type LocalUserSettings,
  type LocalUserTune,
  type MetaEntry,
  type OutboxEntry,
  type SyncTableName,
} from './types'

// The invert setting's key before version 14.
const LEGACY_INVERT_KEY = 'notation_invert'

// The refused scans queued again under a grant or scan tune, kept before version 20.
const LEGACY_SCAN_REQUEUES_KEY = 'scan_requeues'

// The Recordings tab's origin pick, kept before version 28.
const LEGACY_RECORDINGS_ORIGIN_KEY = 'recordings_origin'

// Every store the server refilled as of version 6, plus what could only be pushed in an older
// shape. Recording files and chunks are absent on purpose: they hold audio only this device
// has. A fixed list: the upgrade transaction holds only stores that version has.
const STARTED_OVER = [
  'tunes',
  'user_tunes',
  'lists',
  'list_items',
  'recording_links',
  'recordings',
  'user_settings',
  'outbox',
] as const

/**
 * Make the next pull fetch every row again. Queued changes stay and win over pulled rows that
 * are older, as they always do.
 */
export async function repull(tx: Transaction): Promise<void> {
  await tx.table('meta').delete(META_PULL_CURSOR)
}

/**
 * Empty a database from before version 6 and reset its pull cursor, so the next sync pulls
 * every row again in this version's shape. Unsynced edits are dropped. Recording files, their
 * chunks, and every other meta entry stay. A kept file whose recording row is gone still counts
 * as unsent work, so sign-out keeps the database.
 *
 * The upgrader of versions 5 and 6 only. From version 7 each version's upgrader reshapes rows in place,
 * rewrites queued changes' data into the new shape, keeps every unuploaded recording and its
 * chunks, and calls repull when a new field holds values only the server knows.
 */
async function startOver(tx: Transaction): Promise<void> {
  await Promise.all(STARTED_OVER.map((store) => tx.table(store).clear()))
  await repull(tx)
}

/**
 * Thrown when a newer client wrote the database. Reading it here would show rows in a shape
 * this build does not know, so the app asks for an update and leaves the database untouched.
 */
export class NewerDatabaseError extends Error {
  constructor(name: string, storedVersion: number, buildVersion: number) {
    super(
      `Database ${name} is at version ${storedVersion}, newer than this build's version ${buildVersion}`,
    )
    this.name = 'NewerDatabaseError'
  }
}

/** The Dexie version of a native version, or null when it is not newer than `verno`. */
function newerThan(verno: number, nativeVersion: number): number | null {
  // Dexie stores version n as native version 10n, plus one when it patches a schema in place.
  const version = Math.floor(nativeVersion / 10)
  return version > verno ? version : null
}

/** The version a newer client wrote to the named database, or null when it is not newer. */
async function newerStoredVersion(name: string, verno: number): Promise<number | null> {
  const factory = Dexie.dependencies.indexedDB
  // Firefox before 126 has no databases() and opens a newer database as it is.
  if (!('databases' in factory)) return null
  const stored = (await factory.databases()).find((info) => info.name === name)
  return stored?.version === undefined ? null : newerThan(verno, stored.version)
}

/**
 * How a stored row's coordinates were obtained, null when it has none. The server infers the
 * same origin for the rows it holds and sends them again, so this only keeps a row not yet
 * pushed valid: origin is set exactly when there are coordinates.
 */
function inferPlaceOrigin(row: Record<string, unknown>): string | null {
  if (row.place_lat == null) return null
  if (row.place_accuracy_m != null) return 'device'
  if (row.place_name != null) return 'picked'
  return row.source === 'upload' ? 'file' : 'picked'
}

const RECORDING_METADATA_KEYS = [
  'notes',
  'players',
  'place_name',
  'place_lat',
  'place_lon',
  'place_accuracy_m',
] as const

const SPLIT_KEYS = ['split_from_id', 'split_id', 'split_size', 'created_by_split_id'] as const

// Frozen at version 24: the defaults an upgrade writes must not follow later changes to the live ones.
const ISOLATE_KEYS = {
  is_mono: null,
  isolate_effect: 'solo',
  isolate_pan_start: -100,
  isolate_pan_end: 100,
  isolate_low_hz: 40,
  isolate_high_hz: 16000,
} as const

// Frozen at version 27, like ISOLATE_KEYS: what a play or practice session written before the
// play history columns reads as.
const PLAY_HISTORY_KEYS = {
  play_events: {
    timed: true,
    skipped: false,
    repeated: false,
    opened_externally: false,
    service: null,
  },
  practice_sessions: { isolate: null },
} as const

// Frozen at version 28: each table's text column of names and the list it became.
const NAME_LIST_COLUMNS = [
  { table: 'recordings', text: 'players', list: 'player_names' },
  { table: 'tunes', text: 'composer', list: 'composer_names' },
  { table: 'user_tunes', text: 'learned_from', list: 'learned_from_names' },
] as const

// Frozen at version 28, as the API's migration froze it: the names in a text column of names.
// Breaks at commas, semicolons, line breaks, and "and", "&", "+", or "/" between spaces; trims,
// single-spaces, drops blanks, keeps the first of names that fold the same, and keeps at most
// the first MAX_NAMES_AT_V28 names.
const MAX_NAMES_AT_V28 = 50
function splitNamesAtV28(text: string | null): string[] {
  if (!text) return []
  const fold = (name: string) =>
    name
      .trim()
      .normalize('NFD')
      .replace(/\p{Mn}/gu, '')
      .toLowerCase()
      .replaceAll('\u03c2', '\u03c3')
  const seen = new Set<string>()
  const names: string[] = []
  for (const part of text.split(/[,;\r\n]/)) {
    for (const piece of ` ${part} `.split(/\s+(?:and|&|\+|\/)(?=\s)/i)) {
      const name = piece.trim().replace(/\s+/g, ' ')
      const key = fold(name)
      if (key === '' || seen.has(key)) continue
      seen.add(key)
      names.push(name)
    }
  }
  return names.slice(0, MAX_NAMES_AT_V28)
}

const RECORDING_SOURCE_KEYS = ['source_name', 'source_url', 'key'] as const

// Frozen at version 28: the source the API's migration gives a live Slippery-Hill import.
const SLIPPERY_HILL_SOURCE_AT_V28 = 'Slippery-Hill'

/**
 * Give a Dexie error the stack of the code that started its transaction, so an error report
 * names that code. Dexie builds most of its errors with no stack, and one raised after a
 * transaction ends would show only Dexie's own frames. Returns a copy of the error with the same
 * type, since callers check it: a failed open rejects every waiting transaction with one error
 * object, and each caller's report must show its own stack.
 */
function withCallerStack(error: unknown, calledFrom: Error): unknown {
  if (!(error instanceof Dexie.DexieError) || error.stack || !calledFrom.stack) return error
  // V8 starts a stack with a header line, "Error" or "Error: "; WebKit and Gecko list only
  // frames. The first frame is the transaction() wrapper, which would head every report.
  const frames = calledFrom.stack
    .replace(/^Error(: )?\n/, '')
    .split('\n')
    .slice(1)
    .join('\n')
  const copy = Object.assign(Object.create(Object.getPrototypeOf(error) as object) as object, error)
  Object.defineProperty(copy, 'stack', {
    value: `${error.name}: ${error.message}\n${frames}`,
    configurable: true,
    writable: true,
  })
  return copy
}

/**
 * Make every `db.transaction()` call reject with `withCallerStack`'s error. A table call made
 * outside one, and a live query, start their own transaction inside Dexie, so their errors still
 * have no stack.
 */
function addCallerStacksToTransactionErrors(db: Dexie): void {
  const startTransaction = db.transaction as (this: Dexie, ...args: unknown[]) => Promise<unknown>
  // Called with its own `this`, not bound to `db`, so Dexie's `db.vip` proxy keeps its access to
  // a database that is still opening.
  function transaction(this: Dexie, ...args: unknown[]): Promise<unknown> {
    // Created now, while the code that starts the transaction is still on the stack.
    const calledFrom = new Error()
    return startTransaction.apply(this, args).catch((error: unknown) => {
      throw withCallerStack(error, calledFrom)
    })
  }
  // An own property, since Dexie's overloads of transaction() cannot be overridden one by one.
  Object.assign(db, { transaction })
}

export class CrosstuneDb extends Dexie {
  // EntityTable<T, K> makes the key property K optional on insert, Dexie's convention for
  // autoincrement keys. These tables use app-supplied ids, so Table<T, string> keeps inserts
  // requiring the full row instead of type-checking a runtime failure.
  tunes!: Table<LocalTune, string>
  user_tunes!: Table<LocalUserTune, string>
  recording_links!: Table<LocalRecordingLink, string>
  lists!: Table<LocalList, string>
  list_items!: Table<LocalListItem, string>
  user_settings!: Table<LocalUserSettings, string>
  places!: Table<LocalPlace, string>
  recordings!: Table<LocalRecording, string>
  recording_loops!: Table<LocalRecordingLoop, string>
  scans!: Table<LocalScan, string>
  scan_files!: Table<ScanFile, string>
  recording_files!: Table<RecordingFile, string>
  recording_chunks!: Table<RecordingChunk, [string, number]>
  play_events!: Table<LocalPlayEvent, string>
  practice_sessions!: Table<LocalPracticeSession, string>
  status_changes!: Table<LocalStatusChange, string>
  scan_views!: Table<LocalScanView, string>
  entitlements!: Table<LocalEntitlement, string>
  outbox!: EntityTable<OutboxEntry, 'seq'>
  meta!: Table<MetaEntry, string>
  private newerChecked: Promise<number | null> | undefined
  private closes = 0
  declare private readonly _state: {
    autoOpen: boolean
    readonly isBeingOpened: boolean
    readonly dbReadyResolve: () => void
  }

  constructor(name: string) {
    super(name)
    // Dexie's own handler, which runs after this one, closes the connection, and the next query
    // opens it again. The check of that open could run before the upgrade ends, and would let it
    // write old rows into the upgraded database.
    this.on('versionchange', (event) => {
      const newerVersion = this.newerVersionOf(event)
      if (newerVersion !== null) this.newerChecked = Promise.resolve(newerVersion)
    })
    addCallerStacksToTransactionErrors(this)
    // Only keys used in where() clauses are indexed. Null is not indexable, so an index on
    // deleted_at holds only tombstones, and archived_at is filtered in memory.
    this.version(5)
      .stores({
        tunes: 'id, title',
        user_tunes: 'id, tune_id',
        recording_links: 'id, tune_id',
        lists: 'id',
        list_items: 'id, list_id, user_tune_id',
        user_settings: 'id',
        recordings: 'id, tune_id',
        recording_files: 'id, local_state',
        recording_chunks: '[recording_id+idx], recording_id',
        outbox: '++seq, &[table+row_id]',
        meta: 'key',
        songs: null,
        user_songs: null,
      })
      .upgrade(startOver)

    this.version(6)
      .stores({
        tunes: 'id, title',
        user_tunes: 'id, tune_id',
        recording_links: 'id, tune_id',
        lists: 'id',
        list_items: 'id, list_id, user_tune_id',
        user_settings: 'id',
        recordings: 'id, tune_id',
        recording_files: 'id, local_state',
        recording_chunks: '[recording_id+idx], recording_id',
        outbox: '++seq, &[table+row_id]',
        meta: 'key',
        songs: null,
        user_songs: null,
      })
      .upgrade(startOver)

    // A new store needs no reshaping, so rows and the outbox stay as they are.
    this.version(7).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id',
      recording_loops: 'id, recording_id',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
      songs: null,
      user_songs: null,
    })

    // Links no longer carry a label, and the API refuses a push that still names one.
    this.version(8)
      .stores({})
      .upgrade(async (tx) => {
        await tx
          .table('recording_links')
          .toCollection()
          .modify((row: Record<string, unknown>) => {
            delete row.label
          })
        await tx
          .table('outbox')
          .filter((entry: OutboxEntry) => entry.table === 'recording_links')
          .modify((entry: OutboxEntry) => {
            if (entry.data) delete entry.data.label
          })
      })

    // The processing watch queries by state, so a write to any other recording passes it by.
    this.version(9).stores({ recordings: 'id, tune_id, state' })

    // Recordings predate provenance; the API refuses a push that leaves it out.
    this.version(10)
      .stores({})
      .upgrade(async (tx) => {
        await tx
          .table('recordings')
          .toCollection()
          .modify((row: Record<string, unknown>) => {
            row.origin ??= 'own'
            row.origin_url ??= null
          })
        await tx
          .table('outbox')
          .filter((entry: OutboxEntry) => entry.table === 'recordings' && entry.data != null)
          .modify((entry: OutboxEntry) => {
            if (!entry.data) return
            entry.data.origin ??= 'own'
            entry.data.origin_url ??= null
          })
      })

    // A database from before these stores holds none of the server's pages, so it pulls every
    // row again to fetch them.
    this.version(11)
      .stores({ notation_pages: 'id, tune_id, state', notation_files: 'id, origin' })
      .upgrade(repull)

    // A recording's one date splits in two. It always said when the row was added; it says
    // when the music was played only for a microphone recording, the one source captured as it
    // was played.
    this.version(12)
      .stores({})
      .upgrade(async (tx) => {
        await tx.table('recordings').toCollection().modify(splitRecordingDate)
        await tx
          .table('outbox')
          .filter((entry: OutboxEntry) => entry.table === 'recordings' && entry.data != null)
          .modify((entry: OutboxEntry) => {
            if (entry.data) splitRecordingDate(entry.data)
          })
      })

    // New stores need no reshaping, so rows and the outbox stay as they are.
    this.version(13).stores({
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
    })

    // The notation stores become the scan stores. Rows, images, queued changes, and the invert
    // setting move across, so pending uploads and unsent edits carry on.
    this.version(14)
      .stores({
        scans: 'id, tune_id, state',
        scan_files: 'id, origin',
        notation_pages: null,
        notation_files: null,
      })
      .upgrade(async (tx) => {
        await tx.table('scans').bulkPut(await tx.table('notation_pages').toArray())
        await tx.table('scan_files').bulkPut(await tx.table('notation_files').toArray())
        await tx
          .table('outbox')
          .filter((entry: { table: string }) => entry.table === 'notation_pages')
          .modify((entry: { table: string }) => {
            entry.table = 'scans'
          })
        const invert = await tx.table('meta').get(LEGACY_INVERT_KEY)
        if (invert) {
          await tx.table('meta').put({ key: META_SCAN_INVERT, value: invert.value })
          await tx.table('meta').delete(LEGACY_INVERT_KEY)
        }
      })

    this.version(15).stores({ scan_views: 'id, started_at' })

    this.version(16).stores({ entitlements: 'id' }).upgrade(repull)

    // Indexes scan files by upload error, so a query by error never reads their images.
    this.version(17).stores({ scan_files: 'id, origin, error' })

    // A row stored before the trial's start was synced reads as having none until the server's
    // copy, which carries it, arrives.
    this.version(18)
      .stores({})
      .upgrade(async (tx) => {
        await tx
          .table('entitlements')
          .toCollection()
          .modify((row: Record<string, unknown>) => {
            row.trial_starts_at ??= null
          })
      })

    // A row stored before paid grants were synced reads as having none until the server's
    // copy, which carries them, arrives.
    this.version(19)
      .stores({})
      .upgrade(async (tx) => {
        await tx
          .table('entitlements')
          .toCollection()
          .modify((row: Record<string, unknown>) => {
            row.paid_grants ??= []
          })
      })

    // A scan refused as Premium only waits as a held change, so nothing reads the requeue list.
    this.version(20)
      .stores({})
      .upgrade(async (tx) => {
        await tx.table('meta').delete(LEGACY_SCAN_REQUEUES_KEY)
      })

    // Recordings gain notes, players, and a place; the API refuses a push that leaves them out.
    this.version(21)
      .stores({})
      .upgrade(async (tx) => {
        const fill = (row: Record<string, unknown>) => {
          for (const key of RECORDING_METADATA_KEYS) row[key] ??= null
        }
        await tx.table('recordings').toCollection().modify(fill)
        await tx
          .table('outbox')
          .filter((entry: OutboxEntry) => entry.table === 'recordings' && entry.data != null)
          .modify((entry: OutboxEntry) => {
            if (entry.data) fill(entry.data)
          })
      })

    // Saved places are a new synced table, and recordings gain the link to one and how their
    // coordinates were obtained. Places another device saved sit behind the pull cursor, which
    // skipped them before this build stored the table, so the next pull fetches every row again.
    this.version(22)
      .stores({ places: 'id' })
      .upgrade(async (tx) => {
        await repull(tx)
        await tx
          .table('recordings')
          .toCollection()
          .modify((row: Record<string, unknown>) => {
            row.place_id ??= null
            row.place_origin ??= inferPlaceOrigin(row)
          })
        // A queued change that predates the fields carries them from its row, so a pushed
        // upsert never leaves them out. The row is gone when only the change is left.
        const queued = await tx
          .table('outbox')
          .filter((entry: OutboxEntry) => entry.table === 'recordings' && entry.data != null)
          .toArray()
        for (const entry of queued) {
          const row = await tx.table('recordings').get(entry.row_id)
          if (!entry.data || !row || 'place_origin' in entry.data) continue
          entry.data.place_id = row.place_id
          entry.data.place_origin = row.place_origin
          await tx.table('outbox').put(entry)
        }
      })

    // Recordings gain the links a split makes between a parent recording and its pieces.
    this.version(23)
      .stores({ recordings: 'id, tune_id, state, split_from_id' })
      .upgrade(async (tx) => {
        const fill = (row: Record<string, unknown>) => {
          for (const key of SPLIT_KEYS) row[key] ??= null
        }
        await tx
          .table('recordings')
          .toCollection()
          .modify((row: Record<string, unknown>) => {
            fill(row)
            row.split_completed_id ??= null
          })
        await tx
          .table('outbox')
          .filter((entry: OutboxEntry) => entry.table === 'recordings' && entry.data != null)
          .modify((entry: OutboxEntry) => {
            if (entry.data) fill(entry.data)
          })
      })

    // Recordings gain the isolate setting and the mono flag.
    this.version(24)
      .stores({})
      .upgrade(async (tx) => {
        const fill = (row: Record<string, unknown>) => {
          for (const [key, value] of Object.entries(ISOLATE_KEYS)) row[key] ??= value
        }
        await tx.table('recordings').toCollection().modify(fill)
        await tx
          .table('outbox')
          .filter((entry: OutboxEntry) => entry.table === 'recordings' && entry.data != null)
          .modify((entry: OutboxEntry) => {
            if (entry.data) fill(entry.data)
          })
      })

    // Indexes recordings by deletion, so counting live ones reads the index, not every row.
    this.version(25).stores({ recordings: 'id, tune_id, state, split_from_id, deleted_at' })

    // Recording files gain the upload hand-off the service worker sends. No upgrader: a row
    // without the field has no hand-off, and rewriting every row would copy every blob.
    this.version(26).stores({})

    // Plays gain whether they were timed, skipped, or replayed, and a link's service; practice
    // sessions gain the Isolate effect.
    this.version(27)
      .stores({})
      .upgrade(async (tx) => {
        for (const [table, defaults] of Object.entries(PLAY_HISTORY_KEYS)) {
          const fill = (row: Record<string, unknown>) => {
            for (const [key, value] of Object.entries(defaults)) row[key] ??= value
          }
          await tx.table(table).toCollection().modify(fill)
          await tx
            .table('outbox')
            .filter((entry: OutboxEntry) => entry.table === table && entry.data != null)
            .modify((entry: OutboxEntry) => {
              if (entry.data) fill(entry.data)
            })
        }
      })

    // Recordings gain a source and a key, and each text column of names gains a list beside it.
    // Each row gets the values the API's migration gave it, since a push can run before the
    // repull and would otherwise send them as empty. A row pulled with a value keeps it. Queued
    // changes stay as they are: a change that leaves a field out keeps the server's value.
    this.version(28)
      .stores({})
      .upgrade(async (tx) => {
        await repull(tx)
        await tx.table('meta').delete(LEGACY_RECORDINGS_ORIGIN_KEY)
        for (const { table, text, list } of NAME_LIST_COLUMNS) {
          await tx
            .table(table)
            .toCollection()
            .modify((row: Record<string, unknown>) => {
              row[list] ??= splitNamesAtV28(typeof row[text] === 'string' ? row[text] : null)
              if (table !== 'recordings') return
              if (
                row.source_name === undefined &&
                row.origin === 'slippery_hill' &&
                row.deleted_at == null
              ) {
                row.source_name = SLIPPERY_HILL_SOURCE_AT_V28
                row.source_url = row.origin_url ?? null
              }
              for (const key of RECORDING_SOURCE_KEYS) row[key] ??= null
            })
        }
      })

    // Recordings gain tunings, and links gain a key and tunings. A row pulled with a value keeps
    // it, and queued changes stay as they are: a change that leaves a field out keeps the
    // server's value.
    this.version(29)
      .stores({})
      .upgrade(async (tx) => {
        await repull(tx)
        await tx
          .table('recordings')
          .toCollection()
          .modify((row: Record<string, unknown>) => {
            row.tunings ??= {}
          })
        await tx
          .table('recording_links')
          .toCollection()
          .modify((row: Record<string, unknown>) => {
            row.key ??= null
            row.mode ??= null
            row.tunings ??= {}
          })
      })

    // Queued settings changes gain the time of each AI answer that the person gave. No upgrader: a
    // change without the field has no answer that the person gave.
    this.version(30).stores({})
  }

  /** The version that a newer client is upgrading this database to, or null for any other change. */
  newerVersionOf({ newVersion }: IDBVersionChangeEvent): number | null {
    return newVersion === null ? null : newerThan(this.verno, newVersion)
  }

  // Dexie's auto-open on the first query calls this method too.
  override open() {
    // A failed check must not keep the app from opening its database.
    this.newerChecked ??= newerStoredVersion(this.name, this.verno).catch(() => null)
    const checked = this.newerChecked
    const closesAtOpen = this.closes
    return Dexie.Promise.resolve(checked).then((newerVersion) => {
      // A close or delete during the check wins, or this open would recreate the database.
      if (this.closes !== closesAtOpen) throw new Dexie.DatabaseClosedError()
      if (newerVersion !== null) {
        this.rejectQueriesForNewerDatabase()
        throw new NewerDatabaseError(this.name, newerVersion, this.verno)
      }
      // The next open checks again: a connection that the browser closed hears of no upgrade. A
      // version that `versionchange` recorded since this check stays.
      if (this.newerChecked === checked) this.newerChecked = undefined
      return super.open()
    })
  }

  /**
   * Make queries that auto-opened, and every later one, reject as closed. Dexie waits for a
   * ready promise that only a real open settles, so they would hang. Both fields are Dexie 4
   * private state; re-check them in dexie.mjs when upgrading Dexie.
   */
  private rejectQueriesForNewerDatabase(): void {
    this._state.autoOpen = false
    this._state.dbReadyResolve()
  }

  // delete() closes through this method, so it also cancels a pending open.
  override close(options: { disableAutoOpen: boolean } = { disableAutoOpen: true }) {
    // Dexie closes with disableAutoOpen false to reopen itself; that must not cancel the open.
    if (!options.disableAutoOpen) return super.close(options)
    this.closes += 1
    // A query that auto-opened during the newer check waits on a ready promise that Dexie's
    // close replaces unsettled. Settling it makes that query reject as closed instead of hang.
    // Both fields are Dexie 4 private state; re-check them against _close in dexie.mjs when
    // upgrading Dexie, since the test would not catch a renamed isBeingOpened.
    const settleWaiters = this._state.isBeingOpened ? undefined : this._state.dbReadyResolve
    super.close(options)
    settleWaiters?.()
  }
}

function splitRecordingDate(row: Record<string, unknown>) {
  // A row with added_at already has the new shape, such as one an older tab pulled after the
  // server moved, and its recorded date may be one the server or the user set.
  if (!('recorded_at' in row) || row.added_at != null) return
  row.added_at = row.recorded_at
  if (row.source === 'microphone' && row.recorded_at != null) {
    row.recorded_precision = 'time'
  } else {
    row.recorded_at = null
    row.recorded_precision = null
  }
}

export function databaseName(userId: string): string {
  return `${DATABASE_NAME_PREFIX}${userId}`
}

export function openDatabase(userId: string): CrosstuneDb {
  return new CrosstuneDb(databaseName(userId))
}

export async function deleteDatabase(userId: string): Promise<void> {
  await Dexie.delete(databaseName(userId))
}

type RowsTables = { [K in SyncTableName]: Table<LocalRows[K], string> }

export function rowsTable<T extends SyncTableName>(
  db: CrosstuneDb,
  name: T,
): Table<LocalRows[T], string> {
  // A mapped type indexed by T resolves to Table<LocalRows[T]>, which db[name] does not.
  const tables: RowsTables = {
    tunes: db.tunes,
    user_tunes: db.user_tunes,
    lists: db.lists,
    list_items: db.list_items,
    recording_links: db.recording_links,
    places: db.places,
    recordings: db.recordings,
    scans: db.scans,
    recording_loops: db.recording_loops,
    user_settings: db.user_settings,
  }
  return tables[name]
}

export function syncTables(db: CrosstuneDb): Table[] {
  return TABLE_NAMES.map((name) => db[name])
}

/** The activity history stores, filled by recorded events, their push results, and the events pull. */
export function eventTables(db: CrosstuneDb): Table[] {
  return [db.play_events, db.practice_sessions, db.scan_views, db.status_changes]
}
