import * as Sentry from '@sentry/react'
import type { AnalyticsClient } from '../usage/client'
import { syncFailureReason } from '../usage/failure'
import { ApiError, NetworkError, NoTokenError } from '../api/client'
import type { Change, DeleteAccountOptions, ReadAllowance, ResolveResponse } from '../api/types'
import { readPlan } from '../billing/entitlement'
import { countInvalidChanges, getEventsCursor, getPullCursor } from '../db/meta'
import { isFirstPullPending } from '../db/firstPull'
import { PUSH_BATCH_SIZE, type HeldRows, pendingBatch, readHeldRows } from '../db/outbox'
import { readLocalAudio } from '../db/recordings'
import { eventTables, syncTables, type CrosstuneDb } from '../db/schema'
import { rowKey, type OutboxEntry, type TableName } from '../db/types'
import { type BackgroundUploads, browserBackgroundUploads } from '../platform/backgroundSync'
import { isQuotaError } from '../platform/storage'
import { applyEventsPage, applyPullPage, applyPushResults, type InvalidChange } from './apply'
import { heldBackRows, newRevivalPushState } from './revival'
import { scanDownloadPass, scanUploadPass } from './scanTransfers'
import {
  createDownloadRetries,
  createUploadReports,
  downloadOne,
  downloadPass,
  joinChunkedCaptures,
  nextUploadAttemptAt,
  RETRY_MAX_MS,
  fetchUnstored,
  fetchPeaks,
  recoverInterruptedCaptures,
  refreshAccount,
  uploadPass,
} from './transfers'
import type {
  AIReadOutcome,
  FailedRead,
  PlaceReverseOutcome,
  LinksOutcome,
  PlaceSearchOutcome,
  PlaylistOutcome,
  SearchOutcome,
  SyncApi,
  SyncEngine,
  SyncStatus,
  TransferStatus,
  WithdrawOutcome,
} from './types'
import { isAccountDeleted, isAuthFailure } from './errors'

// The wait shown when a 429 carries no usable Retry-After.
const DEFAULT_RETRY_AFTER_SECONDS = 60

export const BACKOFF_MS = [1000, 2000, 4000, 8000, 16000, 32000, 60000] as const

/**
 * The longest wait before another try while the device's first pull is pending, since the person
 * is looking at a loading screen.
 */
export const FIRST_PULL_RETRY_MS = 2000

export interface EngineOptions {
  db: CrosstuneDb
  api: SyncApi
  analytics: AnalyticsClient
  isOnline?: () => boolean
  batchSize?: number
  onInvalid?: (change: InvalidChange) => void
  /** Where small recording uploads go once the page has reserved them. */
  background?: BackgroundUploads
}

export function classifyFailure(error: unknown, isOnline: () => boolean): SyncStatus {
  if (!isOnline()) return 'offline'
  // No session token and a failed fetch both mean "not reachable right now", not a bug.
  if (error instanceof NoTokenError || error instanceof NetworkError) return 'offline'
  if (isAuthFailure(error)) return 'unauthorized'
  return 'error'
}

/** Say why a read of an import failed with no error answer from the API. */
function failedRead(error: unknown, isOnline: () => boolean): FailedRead {
  if (!isOnline()) return { kind: 'failed', cause: 'offline', hasNoResponse: true }
  if (!(error instanceof NetworkError)) return { kind: 'failed' }
  const { cause } = error
  // WebKit reports a time limit as an AbortError.
  const isTooSlow =
    cause instanceof DOMException && (cause.name === 'TimeoutError' || cause.name === 'AbortError')
  return { kind: 'failed', ...(isTooSlow && { cause: 'timed_out' }), hasNoResponse: true }
}

function reportInvalid({ table, id, reason }: InvalidChange): void {
  console.warn('sync: change rejected', table, id, reason)
  Sentry.captureMessage('sync: change rejected', {
    level: 'warning',
    extra: { table, id, reason },
  })
}

interface Loop<S extends string> {
  /** Run now, or once more after the run in flight. */
  trigger(): Promise<void>
  status(): S
  subscribe(listener: (status: S) => void): () => void
  cancelRetry(): void
  runsStarted(): number
  runsEnded(): number
}

/**
 * A serialized run loop. Triggers while a run is in flight coalesce into one more run
 * after it; a failed run backs off and retries; the first of consecutive failures is reported.
 */
function createLoop<S extends string>({
  idle,
  busy,
  run,
  classify,
  isStopped,
  afterRun,
  onFailure,
  longestRetryMs = () => Infinity,
}: {
  idle: S
  busy: S
  run: () => Promise<void>
  /** The status a failed run leaves behind. 'offline' is expected and never reported. */
  classify: (error: unknown) => S
  isStopped: () => boolean
  afterRun?: () => void
  /** Called when a run fails into a state, other than offline, not yet reported since the last success. */
  onFailure?: (state: S, error: unknown) => void
  /** Caps the wait before the retry of the run that just failed with `error`. */
  longestRetryMs?: (error: unknown) => number
}): Loop<S> {
  let status = idle
  const listeners = new Set<(status: S) => void>()
  let running: Promise<void> | null = null
  let again = false
  let failures = 0
  let reportedFailure: S | null = null
  let retry: ReturnType<typeof setTimeout> | null = null
  let started = 0
  let ended = 0

  function setStatus(next: S) {
    if (status === next) return
    status = next
    for (const listener of listeners) listener(next)
  }

  function cancelRetry() {
    if (retry) clearTimeout(retry)
    retry = null
  }

  function scheduleRetry(error: unknown) {
    cancelRetry()
    const backoff = BACKOFF_MS[Math.min(failures, BACKOFF_MS.length - 1)]!
    const delay = Math.min(backoff, longestRetryMs(error))
    failures++
    retry = setTimeout(() => {
      retry = null
      void trigger()
    }, delay)
  }

  async function runOnce(): Promise<void> {
    started++
    setStatus(busy)
    try {
      await run()
      ended++
      failures = 0
      reportedFailure = null
      cancelRetry()
      setStatus(idle)
    } catch (error) {
      ended++
      const next = classify(error)
      // Report once until a run succeeds: a retry that fails the same way adds nothing.
      if (next !== 'offline' && failures === 0) Sentry.captureException(error)
      if (next !== 'offline' && reportedFailure !== next) {
        reportedFailure = next
        onFailure?.(next, error)
      }
      setStatus(next)
      if (!isStopped()) scheduleRetry(error)
    }
  }

  function trigger(): Promise<void> {
    if (isStopped()) return Promise.resolve()
    if (running) {
      again = true
      return running
    }
    cancelRetry()
    running = (async () => {
      do {
        again = false
        await runOnce()
        afterRun?.()
      } while (again && !isStopped())
    })().finally(() => {
      running = null
    })
    return running
  }

  return {
    trigger,
    status: () => status,
    subscribe(listener) {
      listeners.add(listener)
      return () => listeners.delete(listener)
    },
    cancelRetry,
    runsStarted: () => started,
    runsEnded: () => ended,
  }
}

/**
 * Read the `server_seq` each upsert's local row holds now, by row key, so the server lets a push
 * clear only the job-filled values this device saw. A row the server never returned has none. Read
 * as the batch leaves, not when the change was queued, so a pull in between counts.
 */
async function readBaseServerSeqs(
  db: CrosstuneDb,
  batch: OutboxEntry[],
): Promise<Map<string, number>> {
  const idsByTable = new Map<TableName, string[]>()
  for (const entry of batch) {
    if (entry.op !== 'upsert') continue
    const ids = idsByTable.get(entry.table) ?? []
    ids.push(entry.row_id)
    idsByTable.set(entry.table, ids)
  }
  const seqs = new Map<string, number>()
  // Dexie refuses a transaction over no tables.
  if (idsByTable.size === 0) return seqs
  await db.transaction(
    'r',
    [...idsByTable.keys()].map((table) => db.table(table)),
    async () => {
      for (const [table, ids] of idsByTable) {
        const rows = await db.table<{ server_seq?: number }, string>(table).bulkGet(ids)
        for (const [i, id] of ids.entries()) seqs.set(rowKey(table, id), rows[i]?.server_seq ?? 0)
      }
    },
  )
  return seqs
}

/** Share one in-flight call per key: a second caller gets the first one's promise until it settles. */
function oncePerKey<T>(start: (key: string) => Promise<T>): (key: string) => Promise<T> {
  const inFlight = new Map<string, Promise<T>>()
  return (key) => {
    const existing = inFlight.get(key)
    if (existing) return existing
    const attempt = start(key).finally(() => inFlight.delete(key))
    inFlight.set(key, attempt)
    return attempt
  }
}

export function createSyncEngine({
  db,
  api,
  analytics,
  isOnline = () => navigator.onLine,
  batchSize = PUSH_BATCH_SIZE,
  onInvalid = reportInvalid,
  background = browserBackgroundUploads(),
}: EngineOptions): SyncEngine {
  let stopped = false
  const isStopped = () => stopped
  let accountDeleted = false
  const accountDeletedListeners = new Set<() => void>()
  let syncedAt: string | null = null

  async function push(): Promise<void> {
    const { recordingLimit } = await readPlan(db, new Date())
    // Kept local this push: each is sent at most once, so a full batch of them never stops the
    // entries queued behind.
    const keptLocalThisPush = new Set<string>()
    const revivalPush = newRevivalPushState()
    for (;;) {
      if (stopped) return
      // One read, so a pull in another tab cannot land between a change and the version it goes
      // out with. The server would then take a yes to AI over a no that came after it.
      const { batch, baseServerSeqs } = await db.transaction(
        'r',
        [...syncTables(db), ...eventTables(db), db.meta, db.outbox],
        async () => {
          const batch = await pendingBatch(db, batchSize, {
            recordingLimit,
            skip: keptLocalThisPush,
            holdBack: heldBackRows(revivalPush),
          })
          return { batch, baseServerSeqs: await readBaseServerSeqs(db, batch) }
        },
      )
      if (batch.length === 0) return
      const changes: Change[] = batch.map((entry) => ({
        table: entry.table,
        op: entry.op,
        id: entry.row_id,
        updated_at: entry.updated_at,
        ...(entry.data !== null && { data: entry.data }),
        ...(entry.op === 'upsert' && {
          base_server_seq: baseServerSeqs.get(rowKey(entry.table, entry.row_id)) ?? 0,
        }),
        ...(entry.cascaded && { cascaded: entry.cascaded }),
        ...(entry.resend === true && { resent: true }),
      }))
      const response = await api.push(changes)
      // The outbox keeps the batch for the next push.
      if (stopped) return
      const { invalid, settled, keptLocal, moreToSend } = await applyPushResults(
        db,
        batch,
        response.results,
        { revivalPush },
      )
      for (const change of invalid) onInvalid(change)
      if (invalid.length > 0) await countInvalidChanges(db, invalid.length)
      for (const id of keptLocal) keptLocalThisPush.add(id)
      // A tune queued to come back, and the edits held back behind it, go out in this push. Each
      // tune is queued again and answered at most once per push, so this ends.
      if (moreToSend) continue
      // A batch that neither settles nor keeps anything local would send the same entries forever.
      if ((settled === 0 && keptLocal.length === 0) || batch.length < batchSize) return
    }
  }

  /** Pages from the stored cursor until caught up. A page that lands after a stop is dropped. */
  async function pullPages<P extends { next_since: number; has_more: boolean }>(
    cursor: (db: CrosstuneDb) => Promise<number>,
    fetchPage: (since: number) => Promise<P>,
    applyPage: (page: P) => Promise<void>,
  ): Promise<void> {
    let since = await cursor(db)
    for (;;) {
      if (stopped) return
      const page = await fetchPage(since)
      if (stopped) return
      await applyPage(page)
      since = page.next_since
      if (!page.has_more) return
    }
  }

  let pullsStarted = 0
  /** The callers that wait for a pull whose number is over `after`. */
  const pullWaiters = new Set<{ after: number; end: (isStored: boolean) => void }>()
  async function pull(): Promise<void> {
    const number = ++pullsStarted
    await pullPages(
      getPullCursor,
      (since) => api.pull(since),
      (page) => applyPullPage(db, page.rows, page.next_since, page.has_more),
    )
    // A stopped engine drops the page that lands.
    if (stopped) return
    for (const { after, end } of pullWaiters) if (number > after) end(true)
  }

  /** The held rows as a push started now would judge them. */
  const judgeHeldRows = () =>
    db.transaction(
      'r',
      [db.entitlements, db.meta, db.outbox, db.recordings],
      async (): Promise<HeldRows> =>
        readHeldRows(db, (await readPlan(db, new Date())).recordingLimit),
    )

  /**
   * Pull, and report whether a held recording that waited before it can be sent after it. One the
   * server refuses although this device judges it sendable did not wait, so it never counts, nor
   * does one first held during the pull.
   */
  async function pullFreesHeldRecording(): Promise<boolean> {
    const { waiting } = await judgeHeldRows()
    await pull()
    if (stopped || waiting.size === 0) return false
    const { sendable } = await judgeHeldRows()
    return [...waiting].some((id) => sendable.has(id))
  }

  const pullEvents = () =>
    pullPages(
      getEventsCursor,
      (since) => api.events(since),
      (page) => applyEventsPage(db, page.rows, page.next_since),
    )

  // The sync run and the events pull take turns, so an events page never lands mid-push.
  let turn: Promise<unknown> = Promise.resolve()
  function inTurn(run: () => Promise<void>): Promise<void> {
    const next = turn.then(run)
    turn = next.catch(() => undefined)
    return next
  }

  // One fetch per recording at a time, whether the download pass, a Play tap, or another caller asks.
  const fetchOne = oncePerKey((id) => downloadOne(db, api, id))
  const fetchPeaksOnce = oncePerKey((id) => fetchPeaks(db, api, id))

  const uploadReports = createUploadReports(analytics, isOnline)
  const downloadRetries = createDownloadRetries()
  const scanRetries = createDownloadRetries()

  let uploadWake: ReturnType<typeof setTimeout> | null = null
  function cancelUploadWake() {
    if (uploadWake) clearTimeout(uploadWake)
    uploadWake = null
  }

  /** Run the transfers again when the earliest upload backoff ends, since nothing else may trigger
   * a run then. */
  async function scheduleUploadWake(): Promise<void> {
    const now = Date.now()
    const next = await nextUploadAttemptAt(db, now)
    cancelUploadWake()
    if (stopped || next === null) return
    // Capped, since a clock set back can leave a time further off than any backoff.
    const delay = Math.min(next - now, RETRY_MAX_MS)
    uploadWake = setTimeout(() => {
      uploadWake = null
      void transfers.trigger()
    }, delay)
  }

  function stop() {
    stopped = true
    cancelUploadWake()
    syncing.cancelRetry()
    transfers.cancelRetry()
    for (const { end } of pullWaiters) end(false)
  }

  /** Rethrows every failure, first stopping and telling listeners, once, of a deleted account. */
  async function watchingForDeletion(run: () => Promise<void>): Promise<void> {
    try {
      await run()
    } catch (error) {
      // A stopped engine belongs to a device already leaving, such as one whose own delete
      // is in flight; that leave does the wipe.
      if (isAccountDeleted(error) && !accountDeleted && !stopped) {
        accountDeleted = true
        stop()
        for (const listener of accountDeletedListeners) listener()
      }
      throw error
    }
  }

  /** Files move on their own loop so a long upload never holds up push and pull. */
  const transfers = createLoop<TransferStatus>({
    idle: 'idle',
    busy: 'transferring',
    run: () =>
      watchingForDeletion(async () => {
        // A row's own transient failure is held rather than thrown immediately, so the
        // later passes still run; the first is rethrown below once they have. Scans go
        // first: they are small, and the reading view needs them more than any one recording.
        const scanUploadError = await scanUploadPass(db, api, isStopped)
        if (stopped) return
        const scanDownloadError = await scanDownloadPass(db, api, scanRetries, isStopped).then(
          () => null,
          (error: unknown) => {
            if (isAuthFailure(error)) throw error
            return error
          },
        )
        if (stopped) return
        const uploadError = await uploadPass(db, api, uploadReports, isStopped, background)
        if (stopped) return
        await scheduleUploadWake()
        if (stopped) return
        await joinChunkedCaptures(db)
        if (stopped) return
        await downloadPass(db, api, {
          fetch: fetchOne,
          retries: downloadRetries,
          fetchPeaksFor: fetchPeaksOnce,
          isStopped,
        })
        if (stopped) return
        const held = scanUploadError ?? scanDownloadError ?? uploadError
        if (held) throw held
      }),
    // A failed fetch while the browser reports a connection means the storage host or a
    // CORS rule refused, which would otherwise sit silently under "offline" forever.
    classify: (error) => (!isOnline() || error instanceof NoTokenError ? 'offline' : 'error'),
    isStopped,
  })

  // Never pending again once it ends, so only a run before then reads it.
  let firstPullPending = true
  const syncing = createLoop<SyncStatus>({
    idle: 'idle',
    busy: 'syncing',
    run: () =>
      // A stop while waiting for an events pull, such as a deleted account, means the database
      // may be on its way out.
      inTurn(() =>
        stopped
          ? Promise.resolve()
          : watchingForDeletion(async () => {
              firstPullPending &&= await isFirstPullPending(db)
              // Safe to run every pass: a capture is recovered only once no tab holds its
              // lock, falling back to last-chunk staleness where there is no lock manager.
              await recoverInterruptedCaptures(db)
              await push()
              if (stopped) return
              const freesHeldRecording = await pullFreesHeldRecording()
              if (stopped) return
              try {
                await refreshAccount(db, api, isStopped)
              } catch (error) {
                // The account's storage and country are informational; only an auth failure
                // should fail a sync whose push and pull already landed.
                if (isAuthFailure(error)) throw error
              }
              if (stopped) return
              syncedAt = new Date().toISOString()
              // Queued behind this run, which waiting for it would block forever. A run that fails
              // before this line is retried, and the retry sends the recording.
              if (freesHeldRecording) void syncing.trigger()
            }),
      ),
    classify: (error) => classifyFailure(error, isOnline),
    isStopped,
    // A full device refuses the same page again, so quick tries would only download it over and over.
    longestRetryMs: (error) =>
      firstPullPending && !isQuotaError(error) ? FIRST_PULL_RETRY_MS : Infinity,
    onFailure: (_state, error) =>
      analytics.send('sync_failed', { failure_reason: syncFailureReason(error) }),
    // A pushed row can now take its upload, and a pulled one its download.
    afterRun: () => void transfers.trigger(),
  })

  // The sync loop reports its own failures; a failed pull must not turn a settled withdrawal into one.
  const pullQuietly = () => syncing.trigger().catch(() => {})

  return {
    sync: syncing.trigger,
    pullLatest: () =>
      new Promise<boolean>((resolve) => {
        const waiter = {
          after: pullsStarted,
          end: (isStored: boolean) => {
            pullWaiters.delete(waiter)
            resolve(isStored)
          },
        }
        pullWaiters.add(waiter)
        const endWithout = () => waiter.end(false)
        // The sync loop reports its own failures.
        syncing.trigger().then(endWithout, endWithout)
      }),
    status: syncing.status,
    lastSyncedAt: () => syncedAt,
    syncRunsStarted: syncing.runsStarted,
    syncRunsEnded: syncing.runsEnded,
    subscribe: syncing.subscribe,
    transfer: transfers.trigger,
    transferStatus: transfers.status,
    subscribeTransfer: transfers.subscribe,
    async pullEvents(): Promise<void> {
      if (stopped || !isOnline()) return
      // A stop while waiting for the sync run means the database may be on its way out.
      await inTurn(() => (stopped ? Promise.resolve() : watchingForDeletion(pullEvents)))
    },
    async resolveLink(url: string): Promise<ResolveResponse | null> {
      if (!isOnline()) return null
      try {
        return await api.resolveLink(url)
      } catch {
        return null
      }
    },
    async resolveLinks(urls, signal): Promise<LinksOutcome> {
      if (!isOnline()) return { kind: 'offline' }
      try {
        const { links } = await api.resolveLinks(urls, signal)
        return { kind: 'ok', links }
      } catch (error) {
        if (!(error instanceof ApiError) || error.status !== 429) return { kind: 'failed' }
        // Only `wait` says that the same request can succeed in a moment.
        const canWait = error.problem?.limit === 'wait'
        return { kind: 'rate_limited', waitSeconds: canWait ? error.retryAfterSeconds : null }
      }
    },
    async readTunes(request, signal): Promise<AIReadOutcome> {
      if (!isOnline()) return { kind: 'offline' }
      try {
        const { tunes } = await api.readTunes(request, signal)
        return { kind: 'ok', tunes }
      } catch (error) {
        if (!(error instanceof ApiError)) return failedRead(error, isOnline)
        const { limit, read_failure } = error.problem ?? {}
        if (read_failure === 'not_configured') return { kind: 'unavailable' }
        if (read_failure === 'refused') return { kind: 'unusable', isRefused: true }
        if (read_failure === 'unreadable') return { kind: 'unusable' }
        if (read_failure === 'timed_out') return { kind: 'failed', cause: 'timed_out' }
        if (error.status !== 429 || !limit) return { kind: 'failed' }
        return limit === 'wait'
          ? { kind: 'wait', waitSeconds: error.retryAfterSeconds }
          : { kind: 'limit', limit }
      }
    },
    async readPlaylist(url, position, signal): Promise<PlaylistOutcome> {
      if (!isOnline()) return { kind: 'offline' }
      try {
        const { name, tracks, next_position } = await api.readPlaylist(url, position, signal)
        return { kind: 'ok', name, tracks, nextPosition: next_position }
      } catch (error) {
        if (!(error instanceof ApiError)) return failedRead(error, isOnline)
        if (error.status === 404) return { kind: 'not_found' }
        if (error.status === 503) return { kind: 'unavailable' }
        if (error.status === 504) return { kind: 'too_slow' }
        return error.problem?.limit === 'wait'
          ? { kind: 'wait', waitSeconds: error.retryAfterSeconds }
          : { kind: 'failed' }
      }
    },
    async readAllowance(): Promise<ReadAllowance | null> {
      if (!isOnline()) return null
      try {
        return await api.readAllowance()
      } catch (error) {
        if (error instanceof ApiError || error instanceof NetworkError) return null
        if (error instanceof NoTokenError) return null
        throw error
      }
    },
    async searchRecordings(q, providers, country): Promise<SearchOutcome> {
      if (!isOnline()) return { kind: 'offline' }
      try {
        const { groups } = await api.searchRecordings(q, providers, country)
        return { kind: 'ok', groups }
      } catch (error) {
        if (error instanceof ApiError && error.status === 429) {
          return {
            kind: 'rate_limited',
            retryAfterSeconds: error.retryAfterSeconds ?? DEFAULT_RETRY_AFTER_SECONDS,
          }
        }
        return { kind: 'failed' }
      }
    },
    async searchPlaces(q, near): Promise<PlaceSearchOutcome> {
      if (!isOnline()) return { kind: 'offline' }
      try {
        const { results } = await api.searchPlaces(q, near)
        return { kind: 'ok', results }
      } catch (error) {
        if (error instanceof ApiError && error.status === 429) {
          return {
            kind: 'rate_limited',
            retryAfterSeconds: error.retryAfterSeconds ?? DEFAULT_RETRY_AFTER_SECONDS,
          }
        }
        if (error instanceof ApiError && error.status === 503) return { kind: 'unavailable' }
        return { kind: 'failed' }
      }
    },
    async reversePlace(lat, lon): Promise<PlaceReverseOutcome> {
      if (!isOnline()) return { kind: 'offline' }
      try {
        const place = await api.reversePlace(lat, lon)
        return place ? { kind: 'ok', place } : { kind: 'not_found' }
      } catch (error) {
        if (error instanceof ApiError && error.status === 429) {
          return {
            kind: 'rate_limited',
            retryAfterSeconds: error.retryAfterSeconds ?? DEFAULT_RETRY_AFTER_SECONDS,
          }
        }
        if (error instanceof ApiError && error.status === 503) return { kind: 'unavailable' }
        return { kind: 'failed' }
      }
    },
    async mapKitToken(): Promise<string | null> {
      if (!isOnline()) return null
      try {
        return (await api.mapKitToken()).token
      } catch {
        return null
      }
    },
    async placeSnapshot(query): Promise<string | null> {
      if (!isOnline()) return null
      try {
        return (await api.placeSnapshot(query)).url
      } catch {
        return null
      }
    },
    async download(recordingId: string): Promise<Blob | null> {
      if (!isOnline()) {
        return readLocalAudio(db, await db.recording_files.get(recordingId))
      }
      try {
        return await fetchOne(recordingId)
      } catch {
        return null
      }
    },
    async peaks(recordingId: string): Promise<Uint8Array | null> {
      if (!isOnline()) {
        const file = await db.recording_files.get(recordingId)
        return file?.peaks ?? null
      }
      try {
        return await fetchPeaksOnce(recordingId)
      } catch {
        return null
      }
    },
    fetchFile: (kind, id, signal, readBody) => fetchUnstored(api, kind, id, signal, readBody),
    async retry(recordingId: string): Promise<void> {
      await api.retryRecording(recordingId)
      void syncing.trigger()
    },
    async refreshBilling(): Promise<void> {
      await api.refreshBilling()
    },
    async withdraw(): Promise<WithdrawOutcome> {
      try {
        await api.withdraw()
      } catch (caught) {
        if (caught instanceof ApiError && caught.status === 409) {
          // A refusal means the row is stale (window closed, already withdrawn), so pull it.
          await pullQuietly()
          const reason = caught.problem?.reason
          return reason === 'window_closed' || reason === 'already_withdrawn' ? reason : 'refused'
        }
        return 'failed'
      }
      // Returns only once the ended plan is local, so the caller's control never outlives it.
      await pullQuietly()
      return 'withdrawn'
    },
    async deleteAccount(options?: DeleteAccountOptions): Promise<void> {
      await api.deleteAccount(options)
    },
    onAccountDeleted(listener) {
      accountDeletedListeners.add(listener)
      return () => {
        accountDeletedListeners.delete(listener)
      }
    },
    stop,
    resume() {
      stopped = false
    },
  }
}
