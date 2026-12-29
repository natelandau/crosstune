import { afterEach, beforeEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import { noopAnalytics } from '../usage/client'
import { recordingAnalytics } from '../usage/testing'
import type { Problem } from '../api/types'
import { ApiError, NetworkError, NoTokenError, TransferError } from '../api/client'
import { recordEvent } from '../commands/events'
import { createTune, deleteTune, setPlaySource, updateTune } from '../commands/tunes'
import { createList, deleteList } from '../commands/lists'
import { addLoop } from '../commands/loops'
import { deleteRecording, updateRecording } from '../commands/recordings'
import { addScans } from '../commands/scans'
import {
  getEventsCursor,
  getInvalidChangeCount,
  getLocalOnlyRows,
  getPullCursor,
  getStorage,
  addLocalOnlyRows,
} from '../db/meta'
import { enqueue, pendingBatch, pendingFor } from '../db/outbox'
import type { CrosstuneDb } from '../db/schema'
import type { LocalEntitlement, LocalRecording } from '../db/types'
import { openTestDb } from '../test/db'
import { sessionToken } from '../test/sessionToken'
import { testApiClient } from '../test/testApiClient'
import { createFakeApi, recordingApplied, serverRecording, serverTune } from '../test/fakeApi'
import { captureRecording } from '../test/recordings'
import {
  entitlementRow,
  oldestRecordings,
  playEventRow,
  recordingRow,
  scanViewRow,
  tuneRow,
  userTuneRow,
} from '../test/rows'
import { putRow, recordingTx } from '../commands/write'
import { pollStill } from '../test/stillPoll'
import { retryDelayMs } from './transfers'
import { applyPullPage } from './apply'
import { BACKOFF_MS, FIRST_PULL_RETRY_MS, classifyFailure, createSyncEngine } from './engine'
import {
  ACCOUNT_DELETED_PROBLEM,
  MISSING_RECORDING_REASON,
  PREMIUM_REQUIRED_REASON,
} from './errors'
import type { Provider } from '../api/vocabulary'
import type { Change, ChangeResult, EventRow, PullRow, RecordingRow } from '../api/types'
import type {
  AIReadOutcome,
  FailedReadCause,
  LinksOutcome,
  PlaylistOutcome,
  SyncApi,
  SyncEngine,
  SyncStatus,
} from './types'

let db: CrosstuneDb
let fake: ReturnType<typeof createFakeApi>

beforeEach(() => {
  db = openTestDb()
  fake = createFakeApi()
})

afterEach(async () => {
  vi.useRealTimers()
})

function trackStatuses(engine: { subscribe: (l: (s: SyncStatus) => void) => () => void }) {
  const seen: SyncStatus[] = []
  engine.subscribe((s) => seen.push(s))
  return seen
}

// fake-indexeddb schedules its callbacks with the real setImmediate, not the faked
// setTimeout, so advancing the fake clock alone never resolves a pending IDB request;
// drain the real macrotask queue in the same way.
function realTick(): Promise<void> {
  return new Promise((resolve) => setImmediate(resolve))
}

async function drainRealTasks(iterations = 50): Promise<void> {
  for (let i = 0; i < iterations; i++) await realTick()
}

function refusal(reason: string | undefined): ApiError {
  return new ApiError(409, {
    type: 'urn:crosstune:withdrawal-refused',
    title: 'Refused',
    status: 409,
    reason,
  } as Problem)
}

describe('createSyncEngine', () => {
  it('passes an Apple code through to the delete request', async () => {
    const deleteAccount = vi.spyOn(fake.api, 'deleteAccount')
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    await engine.deleteAccount({ appleAuthorizationCode: 'c1' })
    expect(deleteAccount).toHaveBeenCalledWith({ appleAuthorizationCode: 'c1' })
  })

  it.each([
    ['withdrawn', null],
    ['refused', refusal(undefined)],
    ['window_closed', refusal('window_closed')],
    ['already_withdrawn', refusal('already_withdrawn')],
    ['refused', refusal('no_web_subscription')],
  ] as const)('withdraw reports %s after pulling', async (outcome, error) => {
    vi.spyOn(fake.api, 'withdraw').mockImplementation(async () => {
      if (error) throw error
    })
    const pull = vi.spyOn(fake.api, 'pull')
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    expect(await engine.withdraw()).toBe(outcome)
    // No poll: the outcome only returns once the pull has run.
    expect(pull).toHaveBeenCalled()
  })

  it('withdraw reports failed for any answer but a refusal', async () => {
    vi.spyOn(fake.api, 'withdraw').mockRejectedValue(new ApiError(503, null))
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    expect(await engine.withdraw()).toBe('failed')
  })

  it('pushes the outbox, then pulls until has_more is false', async () => {
    const { tuneId } = await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    fake.queuePull(
      {
        rows: [{ table: 'tunes', row: serverTune({ id: 'a', server_seq: 10 }) }],
        next_since: 10,
        has_more: true,
      },
      {
        rows: [{ table: 'tunes', row: serverTune({ id: 'b', server_seq: 12 }) }],
        next_since: 12,
        has_more: false,
      },
    )
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    const seen = trackStatuses(engine)
    await engine.sync()
    expect(fake.pushes[0]?.map((c) => c.id)).toContain(tuneId)
    expect(fake.pushes[0]?.[0]?.data).not.toHaveProperty('id')
    expect(fake.pulls).toEqual([0, 10])
    expect(await getPullCursor(db)).toBe(12)
    expect(await db.tunes.count()).toBe(3)
    expect(await pendingBatch(db)).toHaveLength(0)
    expect(seen).toEqual(['syncing', 'idle'])
  })

  it('sends the rows a delete removed locally with its change', async () => {
    const { tuneId, userTuneId } = await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    await db.outbox.clear()
    await deleteTune(db, tuneId, { deleteRecordings: false })
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })

    await engine.sync()

    expect(fake.pushes[0]).toEqual([
      expect.objectContaining({
        table: 'tunes',
        id: tuneId,
        op: 'delete',
        cascaded: [{ table: 'user_tunes', id: userTuneId }],
      }),
    ])
  })

  it('sends an empty cascaded list with a delete that removed nothing else', async () => {
    const listId = await createList(db, 'Tuesday')
    await db.outbox.clear()
    await deleteList(db, listId)
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })

    await engine.sync()

    expect(fake.pushes[0]).toEqual([
      expect.objectContaining({ table: 'lists', id: listId, op: 'delete', cascaded: [] }),
    ])
  })

  it('keeps an entry written while its batch was in flight and pushes it next', async () => {
    vi.useFakeTimers({ toFake: ['Date'] })
    vi.setSystemTime(new Date('2026-09-11T10:00:00.000Z'))
    const { tuneId } = await createTune(
      db,
      { composer_names: [], title: 'v1' },
      { learned_from_names: [], status: 'known' },
    )
    fake.respondToPush(async (changes) => {
      // Give the concurrent write a distinct updated_at, otherwise it can land in the
      // same millisecond as the original and the "changed since sent" check misses it.
      vi.setSystemTime(new Date('2026-09-11T10:00:05.000Z'))
      await updateTune(db, tuneId, { title: 'v2' })
      return changes.map((c) => ({ table: c.table, id: c.id, status: 'applied' as const }))
    })
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    await engine.sync()
    const pending = await pendingBatch(db)
    expect(pending.map((e) => e.data?.title)).toEqual(['v2'])
    fake.respondToPush((changes) =>
      changes.map((c) => ({ table: c.table, id: c.id, status: 'applied' as const })),
    )
    await engine.sync()
    expect(await pendingBatch(db)).toHaveLength(0)
    expect(fake.pushes).toHaveLength(2)
  })

  it('goes offline on a network failure and retries with backoff', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    let online = false
    fake.fail(new NetworkError(new TypeError('Failed to fetch')))
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => online,
    })
    const seen = trackStatuses(engine)
    await engine.sync()
    expect(engine.status()).toBe('offline')

    online = true
    fake.fail(null)
    await vi.advanceTimersByTimeAsync(BACKOFF_MS[0]!)
    await drainRealTasks()
    expect(engine.status()).toBe('idle')
    expect(seen).toEqual(['syncing', 'offline', 'syncing', 'idle'])
  })

  it.each([
    {
      failure: 'a refused token often before the first pull ends',
      error: new ApiError(401, null),
      status: 'unauthorized',
      pulledBefore: false,
      waitsMs: [BACKOFF_MS[0]!, FIRST_PULL_RETRY_MS, FIRST_PULL_RETRY_MS, FIRST_PULL_RETRY_MS],
    },
    {
      failure: 'a refused token ever further apart after the first pull',
      error: new ApiError(401, null),
      status: 'unauthorized',
      pulledBefore: true,
      waitsMs: BACKOFF_MS.slice(0, 4),
    },
    {
      failure: 'a full device ever further apart before the first pull ends',
      error: new DOMException('The device is full', 'QuotaExceededError'),
      status: 'error',
      pulledBefore: false,
      waitsMs: BACKOFF_MS.slice(0, 4),
    },
  ])('retries $failure', async ({ error, status, pulledBefore, waitsMs }) => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    if (pulledBefore) await applyPullPage(db, [], 1)
    fake.fail(error)
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    onTestFinished(() => engine.stop())
    await engine.sync()
    for (const [index, waitMs] of waitsMs.entries()) {
      await vi.advanceTimersByTimeAsync(waitMs - 1)
      expect(engine.syncRunsStarted()).toBe(index + 1)
      await vi.advanceTimersByTimeAsync(1)
      expect(engine.syncRunsStarted()).toBe(index + 2)
      await pollStill(() => engine.status()).toBe(status)
    }
  })

  it('reports error for a server failure while online and stop() cancels the retry', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    fake.fail(new ApiError(500, null))
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    await engine.sync()
    expect(engine.status()).toBe('error')
    engine.stop()
    fake.fail(null)
    await vi.advanceTimersByTimeAsync(BACKOFF_MS[BACKOFF_MS.length - 1]!)
    expect(engine.status()).toBe('error')
    expect(fake.pulls).toHaveLength(0)
  })

  it('coalesces concurrent sync calls', async () => {
    await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    await Promise.all([engine.sync(), engine.sync(), engine.sync()])
    expect(fake.pushes).toHaveLength(1)
    // One pull per full run: proves the coalesced calls still drove a second
    // push+pull cycle after the first, not just a single run three callers awaited.
    expect(fake.pulls).toEqual([0, 0])
  })

  it('stamps lastSyncedAt on every clean run and leaves it alone on a failure', async () => {
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    expect(engine.lastSyncedAt()).toBeNull()
    await engine.sync()
    const first = engine.lastSyncedAt()
    expect(first).not.toBeNull()
    await engine.sync()
    expect(engine.lastSyncedAt()! >= first!).toBe(true)
    fake.fail(new ApiError(500, null))
    const after = engine.lastSyncedAt()
    await engine.sync()
    engine.stop()
    expect(engine.lastSyncedAt()).toBe(after)
  })

  it('counts every sync run that starts and ends, a failed one included', async () => {
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    const ends: number[] = []
    engine.subscribe(() => ends.push(engine.syncRunsEnded()))
    const running = engine.sync()
    expect([engine.syncRunsStarted(), engine.syncRunsEnded()]).toEqual([1, 0])
    await running
    fake.fail(new ApiError(500, null))
    await engine.sync()
    engine.stop()
    expect([engine.syncRunsStarted(), engine.syncRunsEnded()]).toEqual([2, 2])
    // Each end is counted before listeners hear the status change.
    expect(ends).toEqual([0, 1, 1, 2])
  })

  describe('pullLatest', () => {
    const stored = async () => (await db.tunes.toArray()).map(({ id }) => id)
    const page = (id: string, server_seq: number) => ({
      rows: [{ table: 'tunes' as const, row: serverTune({ id, server_seq }) }],
      next_since: server_seq,
      has_more: false,
    })
    function setup() {
      const engine = createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: fake.api,
        isOnline: () => true,
      })
      onTestFinished(() => engine.stop())
      return engine
    }

    it('says that the rows are stored, and that they are not after a failure or a stop', async () => {
      const engine = setup()
      fake.queuePull(page('a', 10))
      expect(await engine.pullLatest()).toBe(true)
      expect(await stored()).toEqual(['a'])
      fake.fail(new NetworkError(new TypeError('Failed to fetch')))
      expect(await engine.pullLatest()).toBe(false)
      fake.fail(null)
      engine.stop()
      expect(await engine.pullLatest()).toBe(false)
    })

    it('ends as the pull is stored, before the account is read', async () => {
      const engine = setup()
      const { me } = fake.api
      let readAccount = () => {}
      vi.spyOn(fake.api, 'me').mockImplementation(
        () => new Promise((resolve) => (readAccount = () => resolve(me()))),
      )
      fake.queuePull(page('a', 10))
      const run = engine.sync()
      expect(await engine.pullLatest()).toBe(true)
      expect(await stored()).toEqual(['a'])
      expect(engine.syncRunsEnded()).toBe(0)
      engine.stop()
      await expect.poll(() => vi.mocked(fake.api.me).mock.calls.length).toBe(1)
      readAccount()
      await run
    })

    it('ends when the engine stops, also during a fetch that gives no answer', async () => {
      const engine = setup()
      const pull = vi.spyOn(fake.api, 'pull').mockReturnValue(new Promise(() => {}))
      const latest = engine.pullLatest()
      await expect.poll(() => pull.mock.calls.length).toBe(1)
      engine.stop()
      expect(await latest).toBe(false)
    })

    it('does not count a pull that began before the call', async () => {
      const engine = setup()
      const pull = vi.spyOn(fake.api, 'pull')
      let endFirst = () => {}
      pull.mockImplementationOnce(
        () => new Promise((resolve) => (endFirst = () => resolve(page('a', 10)))),
      )
      pull.mockRejectedValueOnce(new ApiError(500, null))
      const first = engine.sync()
      await expect.poll(() => pull.mock.calls.length).toBe(1)
      const latest = engine.pullLatest()
      endFirst()
      expect(await latest).toBe(false)
      await first
      expect(await stored()).toEqual(['a'])
    })
  })

  it('arms no retry when stop() lands during an in-flight failure', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    let rejectPush: (error: unknown) => void = () => {}
    fake.respondToPush(
      () =>
        new Promise<never>((_resolve, reject) => {
          rejectPush = reject
        }),
    )
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    const run = engine.sync()
    await drainRealTasks()
    engine.stop()
    rejectPush(new ApiError(500, null))
    await run
    await vi.advanceTimersByTimeAsync(BACKOFF_MS[BACKOFF_MS.length - 1]!)
    await drainRealTasks()
    expect(fake.pushes).toHaveLength(1)
    expect(fake.pulls).toHaveLength(0)

    await engine.sync()
    expect(fake.pushes).toHaveLength(1)
  })

  it('resume() re-enables sync after a stop', async () => {
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    engine.stop()
    await engine.sync()
    expect(fake.pulls).toHaveLength(0)
    engine.resume()
    await engine.sync()
    expect(fake.pulls).toHaveLength(1)
  })

  it('reports a rejected change and counts it', async () => {
    const { tuneId } = await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    fake.respondToPush((changes) =>
      changes.map((c) => ({
        table: c.table,
        id: c.id,
        status: c.id === tuneId ? ('invalid' as const) : ('applied' as const),
        reason: c.id === tuneId ? 'title too long' : null,
      })),
    )
    const onInvalid = vi.fn()
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
      onInvalid,
    })
    await engine.sync()
    expect(onInvalid).toHaveBeenCalledWith({
      table: 'tunes',
      id: tuneId,
      reason: 'title too long',
    })
    expect(await getInvalidChangeCount(db)).toBe(1)
  })

  it('does not count a delete the server never stored as a lost change', async () => {
    const { tuneId } = await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    await deleteTune(db, tuneId, { deleteRecordings: false })
    fake.respondToPush((changes) =>
      changes.map((c) => ({
        table: c.table,
        id: c.id,
        status: 'invalid' as const,
        reason: 'not found',
      })),
    )
    const onInvalid = vi.fn()
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
      onInvalid,
    })
    await engine.sync()
    expect(onInvalid).not.toHaveBeenCalled()
    expect(await getInvalidChangeCount(db)).toBe(0)
    expect(await pendingBatch(db)).toHaveLength(0)
  })

  it('reports unauthorized when the server rejects the session', async () => {
    fake.fail(new ApiError(401, null))
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    await engine.sync()
    expect(engine.status()).toBe('unauthorized')
    engine.stop()
  })

  it('stops and reports a deleted account once when the server says it is gone', async () => {
    const deleted = new ApiError(401, {
      type: ACCOUNT_DELETED_PROBLEM,
      title: 'Unauthorized',
      status: 401,
      detail: 'This account was deleted',
    })
    fake.fail(deleted)
    const onAccountDeleted = vi.fn()
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    engine.onAccountDeleted(onAccountDeleted)
    await engine.sync()
    expect(onAccountDeleted).toHaveBeenCalledOnce()
    // A stopped engine ignores triggers, so no run can touch the database being deleted.
    const pullsBefore = fake.pulls.length
    await engine.sync()
    expect(fake.pulls).toHaveLength(pullsBefore)
    expect(onAccountDeleted).toHaveBeenCalledOnce()
  })

  it('does not report a deleted account once the engine is stopped', async () => {
    let release: () => void = () => {}
    const held = new Promise<void>((resolve) => {
      release = resolve
    })
    const pull = fake.api.pull
    fake.api.pull = async (since) => {
      await held
      return pull(since)
    }
    fake.fail(
      new ApiError(401, {
        type: ACCOUNT_DELETED_PROBLEM,
        title: 'Unauthorized',
        status: 401,
        detail: 'This account was deleted',
      }),
    )
    const onAccountDeleted = vi.fn()
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    engine.onAccountDeleted(onAccountDeleted)
    const run = engine.sync()
    engine.stop()
    release()
    await run
    expect(onAccountDeleted).not.toHaveBeenCalled()
  })

  it('treats a plain 401 as an expired session, not a deleted account', async () => {
    fake.fail(new ApiError(401, null))
    const onAccountDeleted = vi.fn()
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    engine.onAccountDeleted(onAccountDeleted)
    await engine.sync()
    expect(onAccountDeleted).not.toHaveBeenCalled()
    engine.stop()
  })

  it('stops pushing when a full batch settles nothing', async () => {
    await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    fake.respondToPush(() => [])
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
      batchSize: 1,
    })
    await engine.sync()
    expect(fake.pushes).toHaveLength(1)
    expect(await pendingBatch(db)).toHaveLength(2)
  })

  it.each<[string, { batchSize?: number; tuneQueued: boolean; tuneStatus: 'applied' | 'invalid' }]>(
    [
      ['a user tune edit alone', { tuneQueued: false, tuneStatus: 'applied' }],
      [
        'a one-entry batch with the tune queued behind the edit',
        { batchSize: 1, tuneQueued: true, tuneStatus: 'applied' },
      ],
      ['a user tune edit whose tune is refused', { tuneQueued: false, tuneStatus: 'invalid' }],
    ],
  )(
    'sends the tune for %s ahead of the edit once, then ends',
    async (_name, { batchSize, tuneQueued, tuneStatus }) => {
      await db.tunes.put(tuneRow('tune-1', "Cooley's"))
      await db.user_tunes.put(userTuneRow('user-tune-1', 'tune-1'))
      await enqueue(db, {
        table: 'user_tunes',
        row_id: 'user-tune-1',
        op: 'upsert',
        updated_at: '2026-11-03T09:00:00.000Z',
        data: { notes: 'Long B part' },
      })
      if (tuneQueued) {
        await enqueue(db, {
          table: 'tunes',
          row_id: 'tune-1',
          op: 'upsert',
          updated_at: '2026-11-03T09:00:00.000Z',
          data: { title: "Cooley's" },
        })
      }
      // The server answers in order: a user tune edit is stale until its tune comes back.
      let tuneLive = false
      fake.respondToPush((changes) =>
        changes.map((c): ChangeResult => {
          if (c.table === 'tunes') {
            tuneLive = tuneStatus === 'applied'
            return tuneLive
              ? { table: 'tunes', id: c.id, status: 'applied', revived: true }
              : { table: 'tunes', id: c.id, status: 'invalid' }
          }
          return tuneLive
            ? { table: c.table, id: c.id, status: 'applied' }
            : { table: 'user_tunes', id: c.id, status: 'stale', revivable_tune_id: 'tune-1' }
        }),
      )
      const engine = createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: fake.api,
        isOnline: () => true,
        batchSize,
      })

      await engine.sync()

      expect(fake.pushes.map((batch) => batch.map((c) => c.table))).toEqual([
        ['user_tunes'],
        ['tunes'],
        ['user_tunes'],
      ])
      expect(await pendingBatch(db)).toEqual([])
      // A refused tune stays deleted on the server, so the device deletes it too.
      expect((await db.tunes.get('tune-1'))?.deleted_at != null).toBe(tuneStatus === 'invalid')
    },
  )

  it.each<[string, { userTuneFirst: boolean }]>([
    ['the tune edit goes in the batch ahead of the user tune edit', { userTuneFirst: false }],
    ['the user tune edit goes in the batch ahead of the tune edit', { userTuneFirst: true }],
  ])('brings back a tune whose older edit is stale when %s', async (_name, { userTuneFirst }) => {
    const deletedAt = '2026-11-03T08:00:00.000Z'
    await db.tunes.put(tuneRow('tune-1', "Cooley's"))
    await db.user_tunes.put(userTuneRow('user-tune-1', 'tune-1'))
    const tuneEdit = {
      table: 'tunes' as const,
      row_id: 'tune-1',
      op: 'upsert' as const,
      updated_at: '2026-11-03T07:00:00.000Z',
      data: { title: "Cooley's" },
    }
    const userTuneEdit = {
      table: 'user_tunes' as const,
      row_id: 'user-tune-1',
      op: 'upsert' as const,
      updated_at: '2026-11-03T09:00:00.000Z',
      data: { notes: 'Long B part' },
    }
    for (const entry of userTuneFirst ? [userTuneEdit, tuneEdit] : [tuneEdit, userTuneEdit]) {
      await enqueue(db, entry)
    }
    // The server deleted the tune at deletedAt: an older edit is stale, a newer one revives.
    let tuneLive = false
    fake.respondToPush((changes) =>
      changes.map((c): ChangeResult => {
        if (c.table === 'tunes') {
          if (c.updated_at > deletedAt) {
            tuneLive = true
            return { table: 'tunes', id: c.id, status: 'applied', revived: true }
          }
          return {
            table: 'tunes',
            id: c.id,
            status: 'stale',
            row: serverTune({
              id: c.id,
              title: 'deleted',
              updated_at: deletedAt,
              deleted_at: deletedAt,
            }),
          }
        }
        return tuneLive
          ? { table: c.table, id: c.id, status: 'applied' }
          : { table: 'user_tunes', id: c.id, status: 'stale', revivable_tune_id: 'tune-1' }
      }),
    )
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
      batchSize: 1,
    })

    await engine.sync()

    expect(fake.pushes.map((batch) => batch.map((c) => c.table))).toEqual([
      [userTuneFirst ? 'user_tunes' : 'tunes'],
      ['tunes'],
      ['user_tunes'],
    ])
    expect(await pendingBatch(db)).toEqual([])
    const tune = await db.tunes.get('tune-1')
    expect(tune?.deleted_at).toBeNull()
    expect(tune?.title).toBe("Cooley's")
    expect((await db.user_tunes.get('user-tune-1'))?.deleted_at).toBeNull()
  })

  it('sends a re-sent change as resent and leaves the field off every other change', async () => {
    await enqueue(db, {
      table: 'recording_links',
      row_id: 'link-1',
      op: 'upsert',
      updated_at: '2026-11-03T10:00:00.000Z',
      data: { tune_id: 'tune-1' },
      resend: true,
    })
    await enqueue(db, {
      table: 'tunes',
      row_id: 'tune-1',
      op: 'upsert',
      updated_at: '2026-11-03T10:00:00.000Z',
      data: { title: "Cooley's" },
    })
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })

    await engine.sync()

    expect(
      fake.pushes
        .flat()
        .map((change) => [change.table, 'resent' in change ? change.resent : 'absent']),
    ).toEqual([
      ['recording_links', true],
      ['tunes', 'absent'],
    ])
  })

  it('sends each upsert with the server_seq its local row holds when the push starts, 0 for a row the server never returned', async () => {
    await db.tunes.bulkPut([
      tuneRow('held', 'Held', { server_seq: 3 }),
      tuneRow('gone', 'Gone', { server_seq: 5 }),
    ])
    for (const [id, op] of [
      ['held', 'upsert'],
      ['new', 'upsert'],
      ['gone', 'delete'],
    ] as const) {
      await enqueue(db, {
        table: 'tunes',
        row_id: id,
        op,
        updated_at: '2026-11-03T10:00:00.000Z',
        data: op === 'upsert' ? { title: id } : null,
      })
    }
    // A pull after the change was queued moves the row the push says it saw.
    await db.tunes.update('held', { server_seq: 7 })
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })

    await engine.sync()

    expect(fake.pushes[0]?.map((change) => [change.id, change.base_server_seq])).toEqual([
      ['held', 7],
      ['new', 0],
      ['gone', undefined],
    ])
  })

  describe('a clear made while an earlier push of its row is in flight', () => {
    const CLEAR = { recorded_at: null, recorded_precision: null } as const

    /** A timestamp as the server spells it: microseconds and an offset, not the client's form. */
    const serverSpelling = (value: unknown) =>
      typeof value === 'string' ? value.replace(/\.(\d{3})Z$/, '.$1456+00:00') : value

    /** Answer each push as a server that stores each change as sent at `serverSeq`, in its own
     * spelling, after clearing the recorded date of `id` while the first push is in flight. */
    function clearInFlight(id: string, serverSeq: number) {
      let pushes = 0
      fake.respondToPush(async (changes) => {
        if (pushes++ === 0) await updateRecording(db, id, CLEAR)
        return changes.map((change) => {
          const data = Object.fromEntries(
            Object.entries(change.data ?? {}).map(([key, value]) => [key, serverSpelling(value)]),
          )
          return {
            table: change.table,
            id: change.id,
            status: 'applied',
            row: serverRecording({
              ...(data as Partial<RecordingRow>),
              id: change.id,
              updated_at: serverSpelling(change.updated_at) as string,
              server_seq: serverSeq,
            }),
          } as ChangeResult
        })
      })
    }

    const sentBase = (push: number, id: string) =>
      fake.pushes[push]?.find((change) => change.id === id)?.base_server_seq

    it('sends the version the first push stored, so the clear sticks', async () => {
      await db.recordings.put(recordingRow('rec-1', { server_seq: 5 }))
      await updateRecording(db, 'rec-1', { label: 'Reel' })
      clearInFlight('rec-1', 6)
      const engine = createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: fake.api,
        isOnline: () => true,
      })

      await engine.sync()
      await engine.sync()

      expect([sentBase(0, 'rec-1'), sentBase(1, 'rec-1')]).toEqual([5, 6])
      expect(await db.recordings.get('rec-1')).toMatchObject({ label: 'Reel', ...CLEAR })
    })

    it('sends the version the first push of a new recording stored', async () => {
      const id = await captureRecording(db)
      clearInFlight(id, 1)
      const engine = createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: fake.api,
        isOnline: () => true,
      })

      await engine.sync()
      await engine.sync()

      expect([sentBase(0, id), sentBase(1, id)]).toEqual([0, 1])
    })

    it('keeps the old version when the server stored other values than the push sent', async () => {
      await db.recordings.put(recordingRow('rec-1', { server_seq: 5 }))
      await updateRecording(db, 'rec-1', { label: 'Reel' })
      let pushes = 0
      fake.respondToPush(async (changes) => {
        if (pushes++ === 0) await updateRecording(db, 'rec-1', CLEAR)
        return changes.map(
          (change) =>
            ({
              table: change.table,
              id: change.id,
              status: 'applied',
              // A job's date the device never saw, kept by the server over the push.
              row: serverRecording({
                ...(change.data as Partial<RecordingRow>),
                id: change.id,
                updated_at: change.updated_at,
                recorded_at: '1937-01-01T00:00:00Z',
                recorded_precision: 'year',
                server_seq: 6,
              }),
            }) as ChangeResult,
        )
      })
      const engine = createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: fake.api,
        isOnline: () => true,
      })

      await engine.sync()
      await engine.sync()

      expect(sentBase(1, 'rec-1')).toBe(5)
    })
  })

  describe('under the plan', () => {
    const premiumRequired = (changes: Change[]): ChangeResult[] =>
      changes.map((c) =>
        c.table === 'recordings'
          ? { table: c.table, id: c.id, status: 'invalid', reason: PREMIUM_REQUIRED_REASON }
          : { table: c.table, id: c.id, status: 'applied' },
      )

    function engineFor(batchSize?: number) {
      return createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: fake.api,
        isOnline: () => true,
        batchSize,
      })
    }

    it('leaves a local-only recording out with no room, still sends its delete, and keeps nothing local after', async () => {
      await db.entitlements.put(entitlementRow())
      await db.recordings.bulkPut(oldestRecordings())
      const id = await captureRecording(db)
      await addLocalOnlyRows(db, [id])
      const { tuneId } = await createTune(
        db,
        { composer_names: [], title: 'X' },
        { learned_from_names: [], status: 'known' },
      )
      const engine = engineFor()
      await engine.sync()
      expect(fake.pushes.flat().map((c) => c.id)).toContain(tuneId)
      expect(fake.pushes.flat().map((c) => c.id)).not.toContain(id)
      expect(await pendingFor(db, 'recordings', id)).toBeDefined()

      await deleteRecording(db, id)
      // The server never stored the recording, so it refuses the delete.
      fake.respondToPush((changes) =>
        changes.map((c) => ({ table: c.table, id: c.id, status: 'invalid', reason: 'not found' })),
      )
      await engine.sync()
      expect(fake.pushes.at(-1)).toEqual([expect.objectContaining({ id, op: 'delete' })])
      expect(await pendingBatch(db)).toHaveLength(0)
      expect(await getLocalOnlyRows(db)).toEqual(new Set())
      expect(await getInvalidChangeCount(db)).toBe(0)
      engine.stop()
    })

    it('sends a local-only recording once the plan is premium, and releases it when applied', async () => {
      await db.entitlements.put(entitlementRow({ premium_source: 'comp' }))
      const id = await captureRecording(db)
      await addLocalOnlyRows(db, [id])
      const engine = engineFor()
      await engine.sync()
      expect(fake.pushes.flat().map((c) => c.id)).toContain(id)
      expect(await pendingFor(db, 'recordings', id)).toBeUndefined()
      expect(await getLocalOnlyRows(db)).toEqual(new Set())
      engine.stop()
    })

    it('keeps a scan refused for Premium local and unreported, and sends it in the next run', async () => {
      await db.entitlements.put(entitlementRow())
      const { tuneId } = await createTune(
        db,
        { composer_names: [], title: 'Angeline' },
        { learned_from_names: [], status: 'known' },
      )
      const [scanId] = await addScans(db, tuneId, [
        { blob: new Blob(['jpeg'], { type: 'image/jpeg' }), width: 800, height: 1200 },
      ])
      fake.respondToPush((changes) =>
        changes.map((c) =>
          c.table === 'scans'
            ? { table: c.table, id: c.id, status: 'invalid', reason: PREMIUM_REQUIRED_REASON }
            : { table: c.table, id: c.id, status: 'applied' },
        ),
      )
      const onInvalid = vi.fn()
      const engine = createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: fake.api,
        isOnline: () => true,
        onInvalid,
      })
      await engine.sync()
      expect(fake.pushes.flat().map((c) => c.id)).toContain(scanId)
      expect(onInvalid).not.toHaveBeenCalled()
      expect(await getInvalidChangeCount(db)).toBe(0)
      expect(await pendingFor(db, 'scans', scanId!)).toBeDefined()
      expect(await getLocalOnlyRows(db)).toEqual(new Set([scanId]))

      fake.respondToPush((changes) =>
        changes.map((c) => ({ table: c.table, id: c.id, status: 'applied' })),
      )
      await engine.sync()
      engine.stop()
      expect(fake.pushes.at(-1)?.map((c) => c.id)).toContain(scanId)
      expect(await pendingFor(db, 'scans', scanId!)).toBeUndefined()
      expect(await getLocalOnlyRows(db)).toEqual(new Set())
    })

    it("keeps a local-only recording's loop and play with it, and sends them once Premium", async () => {
      await db.entitlements.put(entitlementRow())
      await db.recordings.bulkPut(oldestRecordings())
      const { tuneId, userTuneId } = await createTune(
        db,
        { composer_names: [], title: 'X' },
        { learned_from_names: [], status: 'known' },
      )
      const id = await captureRecording(db, { tuneId })
      const loopId = await addLoop(db, id, { start_ms: 1_000, end_ms: 5_000 })
      await recordEvent(db, 'play_events', playEventRow('play-1', { recording_id: id }))
      await setPlaySource(db, userTuneId, { kind: 'recording', id })
      // The server refuses the new recording and every row that needs it, and takes the pin, whose
      // recording it never checks.
      fake.respondToPush((changes) =>
        changes.map((c) => {
          if (c.table === 'recordings') {
            return { table: c.table, id: c.id, status: 'invalid', reason: PREMIUM_REQUIRED_REASON }
          }
          if (c.table === 'recording_loops' || c.table === 'play_events') {
            return { table: c.table, id: c.id, status: 'invalid', reason: MISSING_RECORDING_REASON }
          }
          return { table: c.table, id: c.id, status: 'applied' }
        }),
      )
      const onInvalid = vi.fn()
      const engine = createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: fake.api,
        isOnline: () => true,
        onInvalid,
      })
      await engine.sync()
      expect(fake.pushes.flat().map((c) => c.id)).toEqual(
        expect.arrayContaining([id, loopId, 'play-1', userTuneId]),
      )
      expect(onInvalid).not.toHaveBeenCalled()
      expect(await getInvalidChangeCount(db)).toBe(0)
      expect(await pendingFor(db, 'user_tunes', userTuneId)).toBeUndefined()
      expect((await pendingBatch(db)).map((entry) => entry.row_id).toSorted()).toEqual(
        [id, loopId, 'play-1'].toSorted(),
      )

      // Still free with no room: the recording and its rows wait out the next push.
      const pushed = fake.pushes.length
      await engine.sync()
      expect(fake.pushes.slice(pushed).flat()).toEqual([])

      await db.entitlements.put(entitlementRow({ premium_source: 'comp' }))
      fake.respondToPush((changes) =>
        changes.map((c) => ({ table: c.table, id: c.id, status: 'applied' })),
      )
      await engine.sync()
      engine.stop()
      expect(
        fake.pushes
          .slice(pushed)
          .flat()
          .map((c) => c.id),
      ).toEqual([id, loopId, 'play-1'])
      expect(await pendingBatch(db)).toHaveLength(0)
      expect(await getLocalOnlyRows(db)).toEqual(new Set())
    })

    /** Queue a recording the server has not stored; the later `day` of two is the newer one. */
    async function queueNew(
      id: string,
      day: number,
      extra: Partial<LocalRecording> = {},
    ): Promise<void> {
      const row = recordingRow(id, {
        created_at: `2026-01-0${day}T00:00:00.000Z`,
        state: 'pending_upload',
        ...extra,
      })
      await recordingTx(db, () => putRow(db, 'recordings', row))
    }

    it.each([
      {
        name: 'a delete in the same push opens room for a held recording',
        accepted: 5,
        queue: async () => {
          await queueNew('held', 1)
          await deleteRecording(db, 'oldest-1')
        },
        held: ['held'],
        refused: [] as string[],
        sent: ['held', 'oldest-1'],
        kept: [],
      },
      {
        name: 'a new recording sent earlier in the run takes the place of a held one',
        accepted: 4,
        queue: async () => {
          await queueNew('new', 2)
          await queueNew('held', 1)
        },
        held: ['held'],
        refused: [] as string[],
        sent: ['new'],
        kept: ['held'],
      },
      {
        name: 'a held recording refused again is sent once, and no newer one passes it',
        accepted: 4,
        queue: async () => {
          await queueNew('held', 1)
          await queueNew('newer', 2)
        },
        held: ['held', 'newer'],
        refused: ['held'],
        sent: ['held'],
        kept: ['held', 'newer'],
      },
      {
        name: 'the second oldest held recording still goes when the oldest of two is refused',
        accepted: 3,
        queue: async () => {
          await queueNew('held', 1)
          await queueNew('newer', 2)
        },
        held: ['held', 'newer'],
        refused: ['held'],
        sent: ['held', 'newer'],
        kept: ['held'],
      },
    ])('on a free plan, $name', async ({ accepted, queue, held, refused, sent, kept }) => {
      await db.entitlements.put(entitlementRow())
      await db.recordings.bulkPut(oldestRecordings(accepted))
      await queue()
      await addLocalOnlyRows(db, held)
      fake.respondToPush((changes) =>
        changes.map((c) =>
          refused.includes(c.id)
            ? { table: c.table, id: c.id, status: 'invalid', reason: PREMIUM_REQUIRED_REASON }
            : recordingApplied(c),
        ),
      )
      const engine = engineFor(1)
      await engine.sync()
      engine.stop()
      expect(fake.pushes.flat().map((c) => c.id)).toEqual(sent)
      expect(await getLocalOnlyRows(db)).toEqual(new Set(kept))
    })

    const pulledEntitlement = (extra: Partial<LocalEntitlement>) =>
      ({
        table: 'entitlements',
        row: { ...entitlementRow(extra), user_id: 'server-user' },
      }) as PullRow
    const pulledDelete = (id: string): PullRow => ({
      table: 'recordings',
      row: serverRecording({ id, deleted_at: '2026-09-11T00:00:00Z' }),
    })

    /** Fill a free plan's places, hold a recording past them, and start an engine whose first pull
     * brings `pulled`. */
    async function engineWithHeldRecording(
      pulled: PullRow[],
      extra: Partial<LocalRecording> = {},
    ): Promise<SyncEngine> {
      await db.entitlements.put(entitlementRow())
      await db.recordings.bulkPut(oldestRecordings())
      await queueNew('held', 1, extra)
      await addLocalOnlyRows(db, ['held'])
      fake.queuePull({ rows: pulled, next_since: 10, has_more: false })
      const engine = engineFor()
      onTestFinished(() => engine.stop())
      return engine
    }

    it.each([
      {
        name: 'a comp arrives',
        pulled: pulledEntitlement({ premium_source: 'comp' }),
        row: {},
      },
      {
        name: 'a purchase arrives for a held split piece',
        pulled: pulledEntitlement({ premium_source: 'stripe', auto_renews: true }),
        row: { split_from_id: 'oldest-1' },
      },
    ])('sends a held recording in one more run when $name in a pull', async ({ pulled, row }) => {
      fake.respondToPush((changes) => changes.map(recordingApplied))
      const engine = await engineWithHeldRecording([pulled], row)
      await engine.sync()
      expect(fake.pushes.map((batch) => batch.map((c) => c.id))).toEqual([['held']])
      expect(fake.pulls).toHaveLength(2)
      expect(await getLocalOnlyRows(db)).toEqual(new Set())
    })

    it('starts no second run for a held recording the server refuses again', async () => {
      fake.respondToPush(premiumRequired)
      const engine = await engineWithHeldRecording([pulledEntitlement({ premium_source: 'comp' })])
      await engine.sync()
      // The pull frees it, and the one run that follows sends it and ends.
      expect(fake.pushes.map((batch) => batch.map((c) => c.id))).toEqual([['held']])
      expect(fake.pulls).toHaveLength(2)

      // Refused earlier in the same run, it could be sent before this pull too.
      fake.queuePull({ rows: [pulledDelete('oldest-1')], next_since: 11, has_more: false })
      await engine.sync()
      expect(fake.pushes).toHaveLength(2)
      expect(fake.pulls).toHaveLength(3)
      expect(await getLocalOnlyRows(db)).toEqual(new Set(['held']))
    })

    it('starts no run when a pull opens room for a held split piece on a free plan', async () => {
      const engine = await engineWithHeldRecording([pulledDelete('oldest-1')], {
        split_from_id: 'oldest-2',
      })
      await engine.sync()
      expect(fake.pushes).toEqual([])
      expect(fake.pulls).toHaveLength(1)
    })

    it('starts no run for a recording another tab finds refused during the pull', async () => {
      // The piece waits for Premium, so the rows are still judged after the pull.
      const engine = await engineWithHeldRecording([pulledDelete('oldest-1')], {
        split_from_id: 'oldest-2',
      })
      const pull = fake.api.pull
      vi.spyOn(fake.api, 'pull').mockImplementationOnce(async (since) => {
        await queueNew('refused', 2)
        await addLocalOnlyRows(db, ['refused'])
        return pull(since)
      })
      await engine.sync()
      expect(fake.pushes).toEqual([])
      expect(fake.pulls).toHaveLength(1)
    })

    it('starts no run when Premium expires during a pull', async () => {
      vi.useFakeTimers({ toFake: ['Date'], now: new Date('2026-06-01T00:00:00Z') })
      fake.respondToPush(premiumRequired)
      const engine = await engineWithHeldRecording([])
      await db.entitlements.put(
        entitlementRow({ premium_source: 'comp', premium_expires_at: '2026-06-01T00:01:00Z' }),
      )
      const pull = fake.api.pull
      vi.spyOn(fake.api, 'pull').mockImplementation((since) => {
        vi.setSystemTime(new Date('2026-06-01T00:02:00Z'))
        return pull(since)
      })
      await engine.sync()
      expect(fake.pushes).toHaveLength(1)
      expect(fake.pulls).toHaveLength(1)
    })

    it('drops a local-only recording that has nothing left in the outbox', async () => {
      await addLocalOnlyRows(db, ['gone'])
      const engine = engineFor()
      await engine.sync()
      engine.stop()
      expect(await getLocalOnlyRows(db)).toEqual(new Set())
    })

    it('ends a push whose results are all kept local instead of resending them', async () => {
      const recordingIds = [
        await captureRecording(db),
        await captureRecording(db),
        await captureRecording(db),
      ]
      fake.respondToPush(premiumRequired)
      const engine = engineFor(2)
      await engine.sync()
      expect(fake.pushes.map((batch) => batch.map((c) => c.id))).toEqual([
        recordingIds.slice(0, 2),
        [recordingIds[2]],
      ])
      expect(await getLocalOnlyRows(db)).toEqual(new Set(recordingIds))
      expect(await getInvalidChangeCount(db)).toBe(0)
      engine.stop()
    })

    it('still pushes an edit queued behind a full batch of local-only recordings', async () => {
      const recordingIds = [
        await captureRecording(db),
        await captureRecording(db),
        await captureRecording(db),
      ]
      const { tuneId } = await createTune(
        db,
        { composer_names: [], title: 'X' },
        { learned_from_names: [], status: 'known' },
      )
      fake.respondToPush(premiumRequired)
      const engine = engineFor(2)
      await engine.sync()
      const sent = fake.pushes.flat().map((c) => c.id)
      expect(sent).toContain(tuneId)
      // Each local-only recording goes out once per push.
      for (const recordingId of recordingIds)
        expect(sent.filter((id) => id === recordingId)).toHaveLength(1)
      expect(await pendingFor(db, 'tunes', tuneId)).toBeUndefined()
      expect((await pendingBatch(db)).map((entry) => entry.row_id)).toEqual(recordingIds)
      engine.stop()
    })
  })

  it('pushes the outbox in batches until it is empty', async () => {
    await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    await createTune(
      db,
      { composer_names: [], title: 'Y' },
      { learned_from_names: [], status: 'known' },
    )
    expect(await pendingBatch(db)).toHaveLength(4)
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
      batchSize: 2,
    })
    await engine.sync()
    expect(fake.pushes.map((batch) => batch.length)).toEqual([2, 2])
    expect(await pendingBatch(db)).toHaveLength(0)
  })

  it('stops notifying a listener that unsubscribed', async () => {
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    const seen: SyncStatus[] = []
    const unsubscribe = engine.subscribe((s) => seen.push(s))
    await engine.sync()
    unsubscribe()
    engine.stop()
    fake.fail(new ApiError(500, null))
    engine.resume()
    await engine.sync()
    expect(engine.status()).toBe('error')
    expect(seen).toEqual(['syncing', 'idle'])
  })

  it('resolves links only when online and never throws', async () => {
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    await expect(engine.resolveLink('https://x')).resolves.toMatchObject({ title: 'Resolved' })
    fake.fail(new TypeError('Failed to fetch'))
    await expect(engine.resolveLink('https://x')).resolves.toBeNull()
    const offline = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => false,
    })
    await expect(offline.resolveLink('https://x')).resolves.toBeNull()
  })

  const RESOLVED = expect.objectContaining({ title: 'Resolved', track_title: null })
  const limitedBy = (limit: Problem['limit'], retryAfter: number | null) =>
    new ApiError(
      429,
      { type: 'about:blank', title: '', status: 429, detail: '', limit },
      retryAfter,
    )
  it.each<[string, Error | null, boolean, LinksOutcome]>([
    ['gives the names', null, true, { kind: 'ok', links: [RESOLVED, RESOLVED] }],
    ['says that it is offline', null, false, { kind: 'offline' }],
    ['says how long to wait', limitedBy('wait', 3), true, { kind: 'rate_limited', waitSeconds: 3 }],
    // A date in the header reads as no number of seconds.
    [
      'has no wait without one',
      limitedBy('wait', null),
      true,
      { kind: 'rate_limited', waitSeconds: null },
    ],
    [
      'has no wait for a daily limit',
      limitedBy('day', 3),
      true,
      { kind: 'rate_limited', waitSeconds: null },
    ],
    ['reports any other failure', new ApiError(500, null), true, { kind: 'failed' }],
  ])('resolveLinks %s', async (_name, error, online, outcome) => {
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => online,
    })
    if (error) fake.fail(error)
    const { signal } = new AbortController()
    await expect(engine.resolveLinks(['https://x', 'https://y'], signal)).resolves.toEqual(outcome)
  })

  const readFailure = (status: number, read_failure: Problem['read_failure']) =>
    new ApiError(status, { type: 'about:blank', title: '', status, detail: '', read_failure })
  it.each<[string, Error | null, boolean, AIReadOutcome]>([
    ['gives the tunes', null, true, { kind: 'ok', tunes: [] }],
    ['says that it is offline', null, false, { kind: 'offline' }],
    ['says how long to wait', limitedBy('wait', 3), true, { kind: 'wait', waitSeconds: 3 }],
    ['names a used up free plan', limitedBy('free', 3), true, { kind: 'limit', limit: 'free' }],
    ['names a daily limit', limitedBy('day', 3), true, { kind: 'limit', limit: 'day' }],
    ['names a monthly limit', limitedBy('month', 3), true, { kind: 'limit', limit: 'month' }],
    ['reports a limit it does not know', limitedBy(undefined, 3), true, { kind: 'failed' }],
    ['says that reading is off', readFailure(503, 'not_configured'), true, { kind: 'unavailable' }],
    [
      'reports a read with no answer',
      readFailure(504, 'timed_out'),
      true,
      { kind: 'failed', cause: 'timed_out' },
    ],
    ['reports a read that broke off', readFailure(502, 'unavailable'), true, { kind: 'failed' }],
    [
      'tells a refusal apart',
      readFailure(502, 'refused'),
      true,
      { kind: 'unusable', isRefused: true },
    ],
    ['tells a bad answer apart', readFailure(502, 'unreadable'), true, { kind: 'unusable' }],
    ['reports any other 503', new ApiError(503, null), true, { kind: 'failed' }],
  ])('readTunes %s', async (_name, error, online, outcome) => {
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => online,
    })
    if (error) fake.fail(error)
    const { signal } = new AbortController()
    await expect(engine.readTunes({ text: 'x' }, signal)).resolves.toEqual(outcome)
  })

  it.each<[string, Error | null, boolean, PlaylistOutcome]>([
    [
      'gives the part',
      null,
      true,
      { kind: 'ok', name: null, tracks: [], nextPosition: 'after p2' },
    ],
    ['says that it is offline', null, false, { kind: 'offline' }],
    ['says how long to wait', limitedBy('wait', 3), true, { kind: 'wait', waitSeconds: 3 }],
    ['waits for no other limit', limitedBy('day', 3), true, { kind: 'failed' }],
    ['says that nobody can open it', new ApiError(404, null), true, { kind: 'not_found' }],
    ['says that reading is off', new ApiError(503, null), true, { kind: 'unavailable' }],
    ['reports a service that failed', new ApiError(502, null), true, { kind: 'failed' }],
    ['tells a slow service apart', new ApiError(504, null), true, { kind: 'too_slow' }],
    ['reports no session token', new NoTokenError(), true, { kind: 'failed' }],
  ])('readPlaylist %s', async (_name, error, online, outcome) => {
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => online,
    })
    if (error) fake.fail(error)
    const { signal } = new AbortController()
    await expect(engine.readPlaylist('https://x', 'p2', signal)).resolves.toEqual(outcome)
  })

  const lost = (cause: Error) => new NetworkError(cause)
  it.each<[string, Error, boolean, FailedReadCause | undefined]>([
    ['its time limit', lost(new DOMException('', 'TimeoutError')), true, 'timed_out'],
    ['its time limit in WebKit', lost(new DOMException('', 'AbortError')), true, 'timed_out'],
    ['a lost connection', lost(new TypeError('Failed to fetch')), false, 'offline'],
    ['its time limit offline', lost(new DOMException('', 'TimeoutError')), false, 'offline'],
    ['no answer while online', lost(new TypeError('Failed to fetch')), true, undefined],
  ])('an import read that %s ended says so', async (_name, error, isOnlineAfter, cause) => {
    fake.fail(error)
    const { signal } = new AbortController()
    const reads = [
      (engine: SyncEngine) => engine.readTunes({ text: 'x' }, signal),
      (engine: SyncEngine) => engine.readPlaylist('https://x', null, signal),
    ]
    for (const read of reads) {
      // Online as the request goes out.
      const isOnline = vi.fn(() => isOnlineAfter).mockReturnValueOnce(true)
      const engine = createSyncEngine({ analytics: noopAnalytics, db, api: fake.api, isOnline })
      await expect(read(engine)).resolves.toEqual({ kind: 'failed', cause, hasNoResponse: true })
    }
  })

  it.each<[string, Error]>([
    ['an API failure', new ApiError(500, null)],
    ['no connection', new NetworkError(new TypeError('Failed to fetch'))],
    ['no session token', new NoTokenError()],
  ])('readAllowance gives null for %s', async (_name, error) => {
    const engine = createSyncEngine({ analytics: noopAnalytics, db, api: fake.api })
    fake.fail(error)
    await expect(engine.readAllowance()).resolves.toBeNull()
  })

  it('fetchFile reads a recording or a scan through its signed URL and stores neither', async () => {
    const audio = new Blob([new Uint8Array([1, 2])], { type: 'audio/mp4' })
    const image = new Blob([new Uint8Array([3])], { type: 'image/jpeg' })
    fake.recordingStates.set('r1', 'ready')
    fake.objects.set('r1/playback.m4a', audio)
    fake.scanStates.set('p1', 'ready')
    fake.objects.set('p1/scan.jpg', image)
    const engine = createSyncEngine({ analytics: noopAnalytics, db, api: fake.api })

    await expect(engine.fetchFile('recording', 'r1')).resolves.toBe(audio)
    await expect(engine.fetchFile('scan', 'p1')).resolves.toBe(image)
    expect(await db.recording_files.count()).toBe(0)
    expect(await db.scan_files.count()).toBe(0)
  })

  it("fetchFile asks for the signed URL under the caller's signal", async () => {
    fake.recordingStates.set('r1', 'ready')
    fake.objects.set('r1/playback.m4a', new Blob([new Uint8Array([1])]))
    fake.scanStates.set('p1', 'ready')
    fake.objects.set('p1/scan.jpg', new Blob([new Uint8Array([3])]))
    const recording = vi.spyOn(fake.api, 'downloadUrl')
    const scan = vi.spyOn(fake.api, 'scanDownloadUrl')
    const engine = createSyncEngine({ analytics: noopAnalytics, db, api: fake.api })
    const { signal } = new AbortController()

    await engine.fetchFile('recording', 'r1', signal)
    await engine.fetchFile('scan', 'p1', signal)
    expect(recording).toHaveBeenCalledWith('r1', signal)
    expect(scan).toHaveBeenCalledWith('p1', signal)
  })

  it('fetchFile rejects with the failure rather than settling for nothing', async () => {
    const engine = createSyncEngine({ analytics: noopAnalytics, db, api: fake.api })
    fake.fail(new NetworkError(new TypeError('Failed to fetch')))
    await expect(engine.fetchFile('recording', 'r1')).rejects.toBeInstanceOf(NetworkError)
  })

  describe('fetchFile retries', () => {
    const audio = new Blob([new Uint8Array([1])])

    /** An engine whose `step` of the fetch fails once with `error`, then works. */
    function failingOnce(step: 'downloadUrl' | 'getObject', error: unknown) {
      fake.recordingStates.set('r1', 'ready')
      fake.objects.set('r1/playback.m4a', audio)
      const real = fake.api[step] as (...args: never[]) => Promise<unknown>
      let calls = 0
      const failing = vi.fn(async (...args: never[]) => {
        calls += 1
        if (calls === 1) throw error
        return real(...args)
      })
      const engine = createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: { ...fake.api, [step]: failing },
      })
      return { engine, failing }
    }

    it.each([
      ['a network error', 'getObject', new NetworkError(new TypeError('Failed to fetch'))],
      ['a 5xx from the object store', 'getObject', new TransferError(503)],
      ['a 5xx from the API', 'downloadUrl', new ApiError(502, null)],
    ] as const)('tries once more after %s', async (_name, step, error) => {
      const { engine, failing } = failingOnce(step, error)
      await expect(engine.fetchFile('recording', 'r1')).resolves.toBe(audio)
      expect(failing).toHaveBeenCalledTimes(2)
    })

    it('gives up after the second failure', async () => {
      const error = new TransferError(503)
      const getObject = vi.fn(async () => {
        throw error
      })
      fake.recordingStates.set('r1', 'ready')
      const engine = createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: { ...fake.api, getObject },
      })
      await expect(engine.fetchFile('recording', 'r1')).rejects.toBe(error)
      expect(getObject).toHaveBeenCalledTimes(2)
    })

    it.each([
      ['a 404 from the object store', 'getObject', new TransferError(404)],
      ['a 409 from the API', 'downloadUrl', new ApiError(409, null)],
    ] as const)('fails at once on %s', async (_name, step, error) => {
      const { engine, failing } = failingOnce(step, error)
      await expect(engine.fetchFile('recording', 'r1')).rejects.toBe(error)
      expect(failing).toHaveBeenCalledOnce()
    })

    it('never retries a fetch its caller aborted', async () => {
      const controller = new AbortController()
      const getObject = vi.fn(async () => {
        controller.abort(new Error('cancelled'))
        throw new NetworkError(new DOMException('aborted', 'AbortError'))
      })
      fake.recordingStates.set('r1', 'ready')
      const engine = createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: { ...fake.api, getObject },
      })
      await expect(engine.fetchFile('recording', 'r1', controller.signal)).rejects.toThrow(
        'cancelled',
      )
      expect(getObject).toHaveBeenCalledOnce()
    })

    it('hands the signal to the object read', async () => {
      const getObject = vi.fn(async (_url: string, _signal?: AbortSignal) => audio)
      fake.recordingStates.set('r1', 'ready')
      const engine = createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: { ...fake.api, getObject },
      })
      const controller = new AbortController()
      await engine.fetchFile('recording', 'r1', controller.signal)
      expect(getObject.mock.calls[0]![1]).toBe(controller.signal)
    })
    it('hands the body reader to the object read on every try', async () => {
      const { engine, failing } = failingOnce('getObject', new TransferError(503))
      const readBody = async (response: Response) => response.blob()
      await engine.fetchFile('recording', 'r1', undefined, readBody)
      expect(failing.mock.calls.map((call) => (call as unknown[])[2])).toEqual([readBody, readBody])
    })
  })

  describe('searchRecordings', () => {
    const providers: Provider[] = ['apple_music']
    const groups = [
      {
        provider: 'apple_music' as const,
        status: 'results' as const,
        results: [],
        search_url: 'u',
      },
    ]
    const withSearch = (searchRecordings: SyncApi['searchRecordings'], isOnline = () => true) =>
      createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: { ...fake.api, searchRecordings },
        isOnline,
      })

    it('returns offline without calling the API', async () => {
      const search = vi.fn()
      const engine = withSearch(search, () => false)
      await expect(engine.searchRecordings('so', providers, 'US')).resolves.toEqual({
        kind: 'offline',
      })
      expect(search).not.toHaveBeenCalled()
    })

    it('passes groups through on success', async () => {
      const search = vi.fn(async () => ({ groups }))
      const engine = withSearch(search)
      await expect(engine.searchRecordings('so', providers, 'IE')).resolves.toEqual({
        kind: 'ok',
        groups,
      })
      expect(search).toHaveBeenCalledWith('so', providers, 'IE')
    })

    it('reports a 429 with its Retry-After seconds', async () => {
      const engine = withSearch(async () => {
        throw new ApiError(429, null, 7)
      })
      await expect(engine.searchRecordings('so', providers, 'US')).resolves.toEqual({
        kind: 'rate_limited',
        retryAfterSeconds: 7,
      })
    })

    it('reports other failures as failed', async () => {
      const network = withSearch(async () => {
        throw new NetworkError(new TypeError('x'))
      })
      await expect(network.searchRecordings('so', providers, 'US')).resolves.toEqual({
        kind: 'failed',
      })
      const server = withSearch(async () => {
        throw new ApiError(500, null)
      })
      await expect(server.searchRecordings('so', providers, 'US')).resolves.toEqual({
        kind: 'failed',
      })
    })
  })

  describe('searchPlaces', () => {
    const results = [
      {
        name: 'Galax, VA',
        lat: 36.66,
        lon: -80.92,
        title: 'Galax, VA',
        subtitle: null,
        kind: 'town' as const,
      },
    ]
    const withSearch = (searchPlaces: SyncApi['searchPlaces'], isOnline = () => true) =>
      createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: { ...fake.api, searchPlaces },
        isOnline,
      })

    it('returns offline without calling the API', async () => {
      const search = vi.fn()
      const engine = withSearch(search, () => false)
      await expect(engine.searchPlaces('Ga')).resolves.toEqual({ kind: 'offline' })
      expect(search).not.toHaveBeenCalled()
    })

    it('passes results through on success', async () => {
      const search = vi.fn(async () => ({ results }))
      const engine = withSearch(search)
      await expect(engine.searchPlaces('Ga')).resolves.toEqual({ kind: 'ok', results })
      expect(search).toHaveBeenCalledWith('Ga', undefined)
    })

    it('passes the point the search leans toward', async () => {
      const search = vi.fn(async () => ({ results }))
      await withSearch(search).searchPlaces('Ga', { lat: 1, lon: 2 })
      expect(search).toHaveBeenCalledWith('Ga', { lat: 1, lon: 2 })
    })

    it('reports a 429 with its Retry-After seconds', async () => {
      const engine = withSearch(async () => {
        throw new ApiError(429, null, 7)
      })
      await expect(engine.searchPlaces('Ga')).resolves.toEqual({
        kind: 'rate_limited',
        retryAfterSeconds: 7,
      })
    })

    it('reports a 503 as unavailable', async () => {
      const engine = withSearch(async () => {
        throw new ApiError(503, null)
      })
      await expect(engine.searchPlaces('Ga')).resolves.toEqual({ kind: 'unavailable' })
    })

    it('reports other failures as failed', async () => {
      const network = withSearch(async () => {
        throw new NetworkError(new TypeError('x'))
      })
      await expect(network.searchPlaces('Ga')).resolves.toEqual({ kind: 'failed' })
      const server = withSearch(async () => {
        throw new ApiError(500, null)
      })
      await expect(server.searchPlaces('Ga')).resolves.toEqual({ kind: 'failed' })
    })
  })

  describe('reversePlace', () => {
    const place = { name: 'Galax', address: null, lat: 1, lon: 2 }
    const withReverse = (reversePlace: SyncApi['reversePlace'], isOnline = () => true) =>
      createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: { ...fake.api, reversePlace },
        isOnline,
      })

    it('returns offline without calling the API', async () => {
      const reverse = vi.fn()
      await expect(withReverse(reverse, () => false).reversePlace(1, 2)).resolves.toEqual({
        kind: 'offline',
      })
      expect(reverse).not.toHaveBeenCalled()
    })

    it('hands back the place, or not_found when there is none', async () => {
      await expect(withReverse(async () => place).reversePlace(1, 2)).resolves.toEqual({
        kind: 'ok',
        place,
      })
      await expect(withReverse(async () => null).reversePlace(1, 2)).resolves.toEqual({
        kind: 'not_found',
      })
    })

    it('maps 429, 503, and other failures', async () => {
      const failing = (error: Error) =>
        withReverse(async () => {
          throw error
        }).reversePlace(1, 2)
      await expect(failing(new ApiError(429, null, 7))).resolves.toEqual({
        kind: 'rate_limited',
        retryAfterSeconds: 7,
      })
      await expect(failing(new ApiError(503, null))).resolves.toEqual({ kind: 'unavailable' })
      await expect(failing(new ApiError(500, null))).resolves.toEqual({ kind: 'failed' })
    })
  })

  describe('map services', () => {
    const query = { lat: 1, lon: 2, width: 100, height: 80, scheme: 'light' as const }
    const withApi = (api: Partial<SyncApi>, isOnline = () => true) =>
      createSyncEngine({ analytics: noopAnalytics, db, api: { ...fake.api, ...api }, isOnline })

    it('hands back the token and the snapshot url', async () => {
      const engine = withApi({
        mapKitToken: async () => ({ token: 'jwt', expires_at: '2026-10-21T00:30:00Z' }),
        placeSnapshot: async () => ({ url: 'https://snapshot.test/a.png' }),
      })
      await expect(engine.mapKitToken()).resolves.toBe('jwt')
      await expect(engine.placeSnapshot(query)).resolves.toBe('https://snapshot.test/a.png')
    })

    it('answers null on a failed call or offline, without calling the API offline', async () => {
      const token = vi.fn()
      const snapshot = vi.fn()
      const offline = withApi({ mapKitToken: token, placeSnapshot: snapshot }, () => false)
      await expect(offline.mapKitToken()).resolves.toBeNull()
      await expect(offline.placeSnapshot(query)).resolves.toBeNull()
      expect(token).not.toHaveBeenCalled()
      expect(snapshot).not.toHaveBeenCalled()
      const failing = withApi({
        mapKitToken: async () => {
          throw new ApiError(503, null)
        },
        placeSnapshot: async () => {
          throw new ApiError(503, null)
        },
      })
      await expect(failing.mapKitToken()).resolves.toBeNull()
      await expect(failing.placeSnapshot(query)).resolves.toBeNull()
    })
  })
})

function pulledPlay(id: string, serverSeq: number): EventRow {
  return {
    table: 'play_events',
    row: { ...playEventRow(id), context: 'row', service: null, server_seq: serverSeq },
  }
}

function pulledSession(id: string, serverSeq: number): EventRow {
  return {
    table: 'practice_sessions',
    row: {
      id,
      created_at: '2026-01-01T12:00:00.000Z',
      started_at: '2026-01-01T12:00:00.000Z',
      duration_ms: 60_000,
      recording_id: 'rec-1',
      tune_id: null,
      loop_ids: [],
      speed_percent: 100,
      pitch_cents: 0,
      server_seq: serverSeq,
    },
  }
}

function pulledScanView(id: string, serverSeq: number): EventRow {
  return {
    table: 'scan_views',
    row: { ...scanViewRow(id), context: 'tune', server_seq: serverSeq },
  }
}

function pulledStatusChange(id: string, serverSeq: number): EventRow {
  return {
    table: 'status_changes',
    row: {
      id,
      user_tune_id: 'ut-1',
      from_status: null,
      to_status: 'learning',
      changed_at: '2026-01-01T12:00:00.000Z',
      server_seq: serverSeq,
    },
  }
}

describe('an engine bound to one account', () => {
  const pullPage = (has_more: boolean) =>
    new Response(
      JSON.stringify({
        rows: [{ table: 'tunes', row: serverTune({ id: 'a', server_seq: 10 }) }],
        next_since: 10,
        has_more,
      }),
      { headers: { 'content-type': 'application/json' } },
    )

  it('sends nothing and writes nothing once stopped mid-pull, whoever signs in next', async () => {
    // Clerk's token source follows whoever is signed in, not the engine's account.
    let signedIn: string | null = 'user_a'
    const sent: Request[] = []
    let pulls = 0
    let answerFirstPull: (response: Response) => void = () => {}
    const firstPull = new Promise<Response>((resolve) => (answerFirstPull = resolve))
    const api = testApiClient(
      async (request) => {
        sent.push(request)
        if (new URL(request.url).pathname === '/v1/sync/pull' && ++pulls === 1) return firstPull
        return pullPage(false)
      },
      {
        getToken: async () => (signedIn ? sessionToken(signedIn) : null),
        gatewayRetryDelaysMs: [],
      },
    )
    const engine = createSyncEngine({ analytics: noopAnalytics, db, api, isOnline: () => true })
    const run = engine.sync()
    await expect.poll(() => pulls).toBe(1)
    signedIn = null
    engine.stop()
    signedIn = 'user_b'
    const sentBeforeStop = sent.length
    answerFirstPull(pullPage(true))
    await run
    expect(sent).toHaveLength(sentBeforeStop)
    expect(await db.tunes.count()).toBe(0)
    expect(await getPullCursor(db)).toBe(0)
  })
})

describe('an upload waiting out its backoff', () => {
  const FIRST_DELAY_MS = retryDelayMs(0)
  const slotRefusal = new ApiError(404, null)

  const recordingUpload = {
    capture: () => captureRecording(db),
    uploaded: async (id: string) => (await db.recording_files.get(id))?.local_state === 'uploaded',
  }
  const scanUpload = {
    capture: async () => {
      const { tuneId } = await createTune(
        db,
        { composer_names: [], title: 'Angeline' },
        { learned_from_names: [], status: 'known' },
      )
      const [id] = await addScans(db, tuneId, [
        { blob: new Blob(['jpeg'], { type: 'image/jpeg' }), width: 800, height: 1200 },
      ])
      // The fake's answer to a pushed scan holds no row to store.
      await db.scans.update(id!, { server_seq: 1 })
      return id!
    },
    uploaded: async (id: string) => (await db.scan_files.get(id))?.origin === 'downloaded',
  }

  /** An engine that has sent the row, and backed its file off after `refuse` made the upload fail. */
  async function backedOff({ capture }: typeof recordingUpload, refuse: () => void) {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'Date'] })
    fake.respondToPush((changes) =>
      changes.map((change) =>
        change.table === 'recordings'
          ? recordingApplied(change)
          : { table: change.table, id: change.id, status: 'applied' as const },
      ),
    )
    const id = await capture()
    refuse()
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    onTestFinished(() => engine.stop())
    await engine.sync()
    await engine.transfer()
    fake.failSlot(null)
    fake.failConfirm(null)
    // Sends the row a missing slot queued again, as the outbox watch does.
    await engine.sync()
    await engine.transfer()
    return { id, engine }
  }

  it.each([
    [
      'a recording whose slot request found no row',
      recordingUpload,
      () => fake.failSlot(slotRefusal),
    ],
    [
      'a recording whose slot expired',
      recordingUpload,
      () => fake.failConfirm(new ApiError(409, null)),
    ],
    ['a scan whose slot request found no row', scanUpload, () => fake.failSlot(slotRefusal)],
  ] as const)(
    'sends %s when the backoff ends, with no other trigger',
    async (_name, kind, refuse) => {
      const { id } = await backedOff(kind, refuse)
      await vi.advanceTimersByTimeAsync(FIRST_DELAY_MS - 1)
      await drainRealTasks()
      expect(await kind.uploaded(id)).toBe(false)

      await vi.advanceTimersByTimeAsync(1)
      await pollStill(() => kind.uploaded(id)).toBe(true)
    },
  )

  it('sends nothing when the backoff ends after a stop, even once resumed', async () => {
    const { id, engine } = await backedOff(recordingUpload, () => fake.failSlot(slotRefusal))
    engine.stop()
    engine.resume()
    await vi.advanceTimersByTimeAsync(FIRST_DELAY_MS)
    await drainRealTasks()
    expect(await recordingUpload.uploaded(id)).toBe(false)
  })
})

describe('a response that arrives after a stop', () => {
  it('stores no account details and no sync time', async () => {
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    const me = fake.api.me
    vi.spyOn(fake.api, 'me').mockImplementation(async () => {
      engine.stop()
      return me()
    })

    await engine.sync()

    expect(await getStorage(db)).toBeNull()
    expect(engine.lastSyncedAt()).toBeNull()
  })
})

describe('events', () => {
  it('pullEvents pages until caught up and stores the cursor', async () => {
    fake.queueEvents(
      {
        rows: [pulledPlay('play-1', 3), pulledSession('session-1', 5)],
        next_since: 5,
        has_more: true,
      },
      {
        rows: [pulledScanView('view-1', 7), pulledStatusChange('change-1', 9)],
        next_since: 9,
        has_more: false,
      },
    )
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    await engine.pullEvents()
    expect(fake.eventPulls).toEqual([0, 5])
    expect(await getEventsCursor(db)).toBe(9)
    expect(await db.scan_views.get('view-1')).toEqual(pulledScanView('view-1', 7).row)
    expect(await db.play_events.get('play-1')).toEqual(pulledPlay('play-1', 3).row)
    expect(await db.practice_sessions.get('session-1')).toEqual(pulledSession('session-1', 5).row)
    expect(await db.status_changes.get('change-1')).toEqual(pulledStatusChange('change-1', 9).row)
    expect(await getPullCursor(db)).toBe(0)

    await engine.pullEvents()
    expect(fake.eventPulls).toEqual([0, 5, 9])
  })

  it('events pull keeps applied pages when a later page fails', async () => {
    fake.queueEvents(
      { rows: [pulledPlay('play-1', 3)], next_since: 3, has_more: true },
      new ApiError(500, null),
    )
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    await expect(engine.pullEvents()).rejects.toThrow(ApiError)
    expect(await getEventsCursor(db)).toBe(3)
    expect(await db.play_events.count()).toBe(1)

    fake.queueEvents({ rows: [pulledPlay('play-2', 4)], next_since: 4, has_more: false })
    await engine.pullEvents()
    expect(fake.eventPulls).toEqual([0, 3, 3])
    expect(await getEventsCursor(db)).toBe(4)
    expect(await db.play_events.count()).toBe(2)
  })

  it('pullEvents does nothing offline', async () => {
    fake.queueEvents({ rows: [pulledPlay('play-1', 3)], next_since: 3, has_more: false })
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => false,
    })
    await engine.pullEvents()
    expect(fake.eventPulls).toEqual([])
    expect(await getEventsCursor(db)).toBe(0)
    expect(await db.play_events.count()).toBe(0)
  })

  it('push applies an event result into its store', async () => {
    const play = playEventRow('play-1')
    await recordEvent(db, 'play_events', play)
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    await engine.sync()
    expect(fake.pushes[0]).toEqual([
      {
        table: 'play_events',
        op: 'upsert',
        id: 'play-1',
        updated_at: play.created_at,
        data: expect.not.objectContaining({ id: expect.anything() }),
        base_server_seq: 0,
      },
    ])
    expect(await db.play_events.get('play-1')).toEqual({ ...play, server_seq: 1 })
    expect(await pendingBatch(db)).toHaveLength(0)
  })

  it('push applies a scan view result into its store', async () => {
    const view = scanViewRow('view-1', { context: 'row' })
    await recordEvent(db, 'scan_views', view)
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    await engine.sync()
    expect(fake.pushes[0]?.map((c) => [c.table, c.op, c.id])).toEqual([
      ['scan_views', 'upsert', 'view-1'],
    ])
    expect(await db.scan_views.get('view-1')).toEqual({ ...view, server_seq: 1 })
    expect(await pendingBatch(db)).toHaveLength(0)
  })

  it('a sync queued behind an events pull that finds the account deleted never pushes', async () => {
    await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    let release!: () => void
    const gate = new Promise<void>((resolve) => {
      release = resolve
    })
    const api: SyncApi = {
      ...fake.api,
      async events() {
        await gate
        throw new ApiError(401, {
          type: ACCOUNT_DELETED_PROBLEM,
          title: 'Unauthorized',
          status: 401,
          detail: 'This account was deleted',
        })
      },
    }
    const engine = createSyncEngine({ analytics: noopAnalytics, db, api, isOnline: () => true })
    const onAccountDeleted = vi.fn()
    engine.onAccountDeleted(onAccountDeleted)
    const pulling = engine.pullEvents()
    const syncing = engine.sync()
    expect(engine.status()).toBe('syncing')
    release()
    await expect(pulling).rejects.toThrow(ApiError)
    await syncing
    expect(onAccountDeleted).toHaveBeenCalledOnce()
    expect(fake.pushes).toEqual([])
    expect(fake.pulls).toEqual([])
  })

  it('pullEvents waits for a push in flight', async () => {
    await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    const order: string[] = []
    let release!: () => void
    const gate = new Promise<void>((resolve) => {
      release = resolve
    })
    fake.respondToPush(async (changes) => {
      await gate
      order.push('push')
      return changes.map((c) => ({ table: c.table, id: c.id, status: 'applied' as const }))
    })
    const api: SyncApi = {
      ...fake.api,
      async events(since) {
        order.push('events')
        return fake.api.events(since)
      },
    }
    const engine = createSyncEngine({ analytics: noopAnalytics, db, api, isOnline: () => true })
    const syncing = engine.sync()
    await expect.poll(() => fake.pushes.length).toBe(1)
    const pulling = engine.pullEvents()
    // Reads queued after the events pull's own cursor read: an overlapping pull would have
    // called the API by the time they land. The order below holds however the race goes.
    await getEventsCursor(db)
    await getEventsCursor(db)
    release()
    await Promise.all([syncing, pulling])
    expect(order).toEqual(['push', 'events'])
  })
})

describe('classifyFailure', () => {
  it('maps failures to statuses', () => {
    expect(classifyFailure(new ApiError(500, null), () => false)).toBe('offline')
    expect(classifyFailure(new NoTokenError(), () => true)).toBe('offline')
    expect(classifyFailure(new NetworkError(new TypeError('x')), () => true)).toBe('offline')
    expect(classifyFailure(new TypeError('x'), () => true)).toBe('error')
    expect(classifyFailure(new ApiError(401, null), () => true)).toBe('unauthorized')
    expect(classifyFailure(new ApiError(403, null), () => true)).toBe('unauthorized')
    expect(classifyFailure(new ApiError(500, null), () => true)).toBe('error')
  })
})

describe('sync_failed', () => {
  function reporting(isOnline = () => true) {
    const analytics = recordingAnalytics()
    const engine = createSyncEngine({ analytics, db, api: fake.api, isOnline })
    onTestFinished(() => engine.stop())
    return { analytics, engine }
  }

  it('sync_failed once per state across consecutive failures, again after a clean run', async () => {
    const { analytics, engine } = reporting()

    fake.fail(new ApiError(500, null))
    await engine.sync()
    await engine.sync()
    expect(analytics.sends()).toEqual([
      { name: 'sync_failed', props: { failure_reason: 'server_error' } },
    ])

    fake.fail(new ApiError(401, null))
    await engine.sync()
    await engine.sync()
    expect(engine.status()).toBe('unauthorized')
    expect(analytics.sends().map((send) => send.props)).toEqual([
      { failure_reason: 'server_error' },
      { failure_reason: 'auth_expired' },
    ])

    fake.fail(null)
    await engine.sync()
    expect(engine.status()).toBe('idle')
    fake.fail(new ApiError(422, null))
    await engine.sync()
    expect(analytics.sends().map((send) => send.props)).toEqual([
      { failure_reason: 'server_error' },
      { failure_reason: 'auth_expired' },
      { failure_reason: 'other' },
    ])
  })

  it('sync_failed reports a local storage error as other', async () => {
    const { analytics, engine } = reporting()
    vi.spyOn(fake.api, 'pull').mockRejectedValue(new DOMException('full', 'QuotaExceededError'))

    await engine.sync()

    expect(engine.status()).toBe('error')
    expect(analytics.sends()).toEqual([{ name: 'sync_failed', props: { failure_reason: 'other' } }])
  })

  it('sync_failed is never sent while offline', async () => {
    let online = false
    const { analytics, engine } = reporting(() => online)

    fake.fail(new NetworkError(new TypeError('Failed to fetch')))
    await engine.sync()
    expect(engine.status()).toBe('offline')

    online = true
    fake.fail(new NoTokenError())
    await engine.sync()
    expect(engine.status()).toBe('offline')

    fake.fail(new NetworkError(new TypeError('Failed to fetch')))
    await engine.sync()
    expect(engine.status()).toBe('offline')

    expect(analytics.sends()).toEqual([])
  })
})
