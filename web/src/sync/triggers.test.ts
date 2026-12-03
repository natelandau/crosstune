import { liveQuery } from 'dexie'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { ApiError } from '../api/client'
import { recordEvent } from '../commands/events'
import { deleteRecording } from '../commands/recordings'
import { createTune } from '../commands/tunes'
import { putRow, recordingTx } from '../commands/write'
import { getMeta, setMeta } from '../db/meta'
import type { CrosstuneDb } from '../db/schema'
import type { LocalRecording } from '../db/types'
import { countUnsentChanges } from '../db/outbox'
import { openTestDb } from '../test/db'
import { createFakeApi, recordingApplied } from '../test/fakeApi'
import {
  entitlementRow,
  oldestRecordings,
  playEventRow,
  recordingFile,
  recordingRow,
  scanViewRow,
} from '../test/rows'
import { pollStill } from '../test/stillPoll'
import { noopAnalytics } from '../usage/client'
import { createSyncEngine } from './engine'
import { PREMIUM_REQUIRED_PROBLEM, PREMIUM_REQUIRED_REASON } from './errors'
import { PROCESSING_POLL_MS, startSyncTriggers, WRITE_DEBOUNCE_MS } from './triggers'
import type { SyncEngine } from './types'
import { DEFAULT_ISOLATE, isolateToPatch } from '../features/player/isolate/isolateSetting'

function processingRecording(overrides: Partial<LocalRecording> = {}): LocalRecording {
  return {
    id: 'r1',
    created_at: '2026-09-14T00:00:00.000Z',
    updated_at: '2026-09-14T00:00:00.000Z',
    deleted_at: null,
    server_seq: 1,
    tune_id: null,
    label: null,
    source: 'microphone',
    origin: 'own',
    origin_url: null,
    added_at: '2026-09-14T00:00:00.000Z',
    recorded_at: '2026-09-14T00:00:00.000Z',
    recorded_precision: 'time',
    position: 0,
    state: 'processing',
    duration_ms: null,
    playback_mime: null,
    playback_bytes: null,
    error: null,
    trim_start_ms: 0,
    trim_end_ms: null,
    speed_percent: 100,
    pitch_cents: 0,
    source_duration_ms: null,
    playback_start_ms: null,
    playback_end_ms: null,
    playback_rev: null,
    peaks_rev: null,
    is_mono: null,
    ...isolateToPatch(DEFAULT_ISOLATE),
    split_completed_id: null,
    ...overrides,
  }
}

let db: CrosstuneDb

function fakeEngine(): SyncEngine & { calls: number } {
  const engine = {
    calls: 0,
    sync: vi.fn(async () => {
      engine.calls++
    }),
    status: () => 'idle' as const,
    lastSyncedAt: () => null,
    subscribe: () => () => {},
    transfer: async () => {},
    transferStatus: () => 'idle' as const,
    subscribeTransfer: () => () => {},
    resolveLink: async () => null,
    searchRecordings: async () => ({ kind: 'failed' as const }),
    searchPlaces: async () => ({ kind: 'failed' as const }),
    reversePlace: async () => ({ kind: 'failed' as const }),
    mapKitToken: async () => null,
    placeSnapshot: async () => null,
    download: async () => null,
    peaks: async () => null,
    fetchFile: async () => new Blob(),
    retry: async () => {},
    refreshBilling: async () => {},
    withdraw: async () => 'withdrawn' as const,
    deleteAccount: async () => {},
    onAccountDeleted: () => () => {},
    stop: () => {},
    resume: () => {},
    pullEvents: async () => {},
  }
  return engine
}

beforeEach(() => {
  db = openTestDb()
})

afterEach(async () => {
  vi.useRealTimers()
})

// fake-indexeddb runs on the real setImmediate, which the fake timers leave alone.
async function drainRealTasks(): Promise<void> {
  for (let i = 0; i < 500; i++) await new Promise((resolve) => setImmediate(resolve))
}

describe('startSyncTriggers', () => {
  it('syncs on start, on reconnect, and when the tab becomes visible', async () => {
    const engine = fakeEngine()
    const stop = startSyncTriggers(engine, db)
    expect(engine.calls).toBe(1)
    window.dispatchEvent(new Event('online'))
    expect(engine.calls).toBe(2)
    vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('visible')
    document.dispatchEvent(new Event('visibilitychange'))
    expect(engine.calls).toBe(3)
    stop()
    window.dispatchEvent(new Event('online'))
    expect(engine.calls).toBe(3)
  })

  it('ignores a visibilitychange that hides the tab', async () => {
    const engine = fakeEngine()
    const stop = startSyncTriggers(engine, db)
    vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('hidden')
    document.dispatchEvent(new Event('visibilitychange'))
    expect(engine.calls).toBe(1)
    stop()
  })

  it('debounces a sync after local writes', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    const engine = fakeEngine()
    const stop = startSyncTriggers(engine, db, { debounceMs: WRITE_DEBOUNCE_MS })
    await createTune(db, { title: 'A' }, { status: 'known' })
    await createTune(db, { title: 'B' }, { status: 'known' })
    // The live query observes the outbox asynchronously; wait for the debounce timer to exist.
    await vi.waitFor(() => expect(vi.getTimerCount()).toBeGreaterThan(0))
    expect(engine.calls).toBe(1)
    await vi.advanceTimersByTimeAsync(WRITE_DEBOUNCE_MS)
    expect(engine.calls).toBe(2)
    stop()
  })

  it('asks the browser to keep its storage once, after the first unsent edit', async () => {
    const persist = vi.fn()
    const stop = startSyncTriggers(fakeEngine(), db, { persist })
    // Subscribed after the trigger, so when it sees a write the trigger has seen it too.
    const seen: number[] = []
    const watch = liveQuery(() => countUnsentChanges(db)).subscribe((count) => seen.push(count))
    try {
      await recordEvent(db, 'play_events', playEventRow('play-1'))
      await createTune(db, { title: 'A' }, { status: 'known' })
      await expect.poll(() => persist.mock.calls.length).toBe(1)
      const afterFirst = await countUnsentChanges(db)
      await createTune(db, { title: 'B' }, { status: 'known' })
      await expect.poll(() => seen.at(-1)).toBeGreaterThan(afterFirst)
      expect(persist).toHaveBeenCalledOnce()
    } finally {
      watch.unsubscribe()
      stop()
    }
  })

  it('cancels a pending debounce when it stops', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    const engine = fakeEngine()
    const stop = startSyncTriggers(engine, db, { debounceMs: WRITE_DEBOUNCE_MS })
    await createTune(db, { title: 'A' }, { status: 'known' })
    await vi.waitFor(() => expect(vi.getTimerCount()).toBeGreaterThan(0))
    stop()
    expect(vi.getTimerCount()).toBe(0)
    await vi.advanceTimersByTimeAsync(WRITE_DEBOUNCE_MS)
    expect(engine.calls).toBe(1)
  })

  it.each([
    ['play', () => recordEvent(db, 'play_events', playEventRow('play-1'))],
    ['scan view', () => recordEvent(db, 'scan_views', scanViewRow('view-1'))],
  ])('a %s in the outbox does not schedule a sync', async (_name, record) => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    const engine = fakeEngine()
    const stop = startSyncTriggers(engine, db, { debounceMs: WRITE_DEBOUNCE_MS })
    // The same query as the trigger's, subscribed after it, so on each write it re-reads the
    // outbox after the trigger's read; the total proves this run saw the event.
    const seen: number[][] = []
    const watch = liveQuery(async () => [
      await countUnsentChanges(db),
      await db.outbox.count(),
    ]).subscribe((counts) => seen.push(counts))
    try {
      await record()
      await expect.poll(() => seen.at(-1)).toEqual([0, 1])
      expect(vi.getTimerCount()).toBe(0)
      await vi.advanceTimersByTimeAsync(WRITE_DEBOUNCE_MS)
      expect(engine.calls).toBe(1)
    } finally {
      watch.unsubscribe()
      stop()
    }
  })

  it('a real edit with an event pending schedules one sync', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    const engine = fakeEngine()
    const stop = startSyncTriggers(engine, db, { debounceMs: WRITE_DEBOUNCE_MS })
    try {
      await recordEvent(db, 'play_events', playEventRow('play-1'))
      await createTune(db, { title: 'A' }, { status: 'known' })
      await vi.waitFor(() => expect(vi.getTimerCount()).toBeGreaterThan(0))
      await vi.advanceTimersByTimeAsync(WRITE_DEBOUNCE_MS)
      expect(engine.calls).toBe(2)
      await vi.advanceTimersByTimeAsync(WRITE_DEBOUNCE_MS)
      expect(engine.calls).toBe(2)
    } finally {
      stop()
    }
  })

  it('polls while a live recording is uploaded or processing and stops once none remain', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval'] })
    vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('visible')
    await db.recordings.put(processingRecording({ id: 'r1', state: 'uploaded' }))
    const engine = fakeEngine()
    const stop = startSyncTriggers(engine, db)
    await vi.waitFor(() => expect(engine.calls).toBe(1))
    // The processing liveQuery resolves asynchronously; wait for its poll timer to exist.
    await vi.waitFor(() => expect(vi.getTimerCount()).toBeGreaterThan(0))

    await vi.advanceTimersByTimeAsync(PROCESSING_POLL_MS)
    expect(engine.calls).toBe(2)
    await vi.advanceTimersByTimeAsync(PROCESSING_POLL_MS)
    expect(engine.calls).toBe(3)

    await db.recordings.update('r1', { state: 'ready' })
    await vi.waitFor(() => expect(vi.getTimerCount()).toBe(0))
    await vi.advanceTimersByTimeAsync(PROCESSING_POLL_MS)
    expect(engine.calls).toBe(3)
    stop()
  })

  it('does not poll a processing recording while the tab is hidden', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval'] })
    vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('hidden')
    await db.recordings.put(processingRecording({ id: 'r1', state: 'processing' }))
    const engine = fakeEngine()
    const stop = startSyncTriggers(engine, db)
    await vi.waitFor(() => expect(engine.calls).toBe(1))
    await vi.advanceTimersByTimeAsync(PROCESSING_POLL_MS * 2)
    expect(engine.calls).toBe(1)
    stop()
  })

  it('syncs at once for a newly captured recording, before the debounce elapses', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    const engine = fakeEngine()
    const stop = startSyncTriggers(engine, db, { debounceMs: WRITE_DEBOUNCE_MS })
    try {
      await db.recording_files.put(recordingFile('f1', { local_state: 'captured' }))
      await pollStill(() => engine.calls).toBe(2)
    } finally {
      stop()
    }
  })

  it('does not sync at once for a backed-off retry', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    const engine = fakeEngine()
    const stop = startSyncTriggers(engine, db, { debounceMs: WRITE_DEBOUNCE_MS })
    // Same query as the trigger's, subscribed after it, so seeing the row means it saw it too.
    const seen: number[] = []
    const watch = liveQuery(() => db.recording_files.count()).subscribe((n) => seen.push(n))
    try {
      await db.recording_files.put(
        recordingFile('f1', {
          local_state: 'captured',
          upload_attempts: 1,
          next_attempt_at: Date.now() + 60_000,
        }),
      )
      await pollStill(() => seen.at(-1)).toBe(1)
      expect(engine.calls).toBe(1)
    } finally {
      watch.unsubscribe()
      stop()
    }
  })

  it.each([
    // The run that stores it leaves a change waiting, so one more run looks, and sends nothing.
    { server: 'has room', onlyOnServer: [], runs: 3 },
    { server: 'is still full', onlyOnServer: ['from-another-device'], runs: 2 },
  ])(
    'sends a recording refused before a delete again in one later run when the server $server',
    async ({ onlyOnServer, runs }) => {
      vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
      await db.entitlements.put(entitlementRow())
      await db.recordings.bulkPut(oldestRecordings())
      for (const [i, id] of ['older', 'newer'].entries()) {
        const row = recordingRow(id, {
          created_at: `2026-01-0${i + 1}T00:00:00.000Z`,
          state: 'pending_upload',
        })
        await recordingTx(db, () => putRow(db, 'recordings', row))
      }
      await deleteRecording(db, 'oldest-1')

      // The server judges each change in order against what it holds by then.
      const stored = new Set([...oldestRecordings().map((row) => row.id), ...onlyOnServer])
      const fake = createFakeApi()
      fake.respondToPush((changes) =>
        changes.map((c) => {
          if (c.op === 'delete') stored.delete(c.id)
          else if (stored.size >= 5) {
            return { table: c.table, id: c.id, status: 'invalid', reason: PREMIUM_REQUIRED_REASON }
          } else stored.add(c.id)
          return recordingApplied(c)
        }),
      )
      const engine = createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: fake.api,
        isOnline: () => true,
      })
      const stop = startSyncTriggers(engine, db)
      // Subscribed after the triggers, so when it sees a write they have seen every earlier one.
      const seen: number[] = []
      const watch = liveQuery(async () => {
        await countUnsentChanges(db)
        return getMeta(db, 'marker', 0)
      }).subscribe((marker) => seen.push(marker))
      /** Wait until run number `run` ended and the triggers saw every write it made. */
      const runSeen = async (run: number): Promise<void> => {
        await pollStill(() => [fake.pulls.length, engine.status()]).toEqual([run, 'idle'])
        await setMeta(db, 'marker', run)
        await pollStill(() => seen.at(-1)).toBe(run)
      }
      const pushed = () => fake.pushes.map((batch) => batch.map((c) => c.id))

      try {
        await runSeen(1)
        expect(pushed()).toEqual([['older', 'newer', 'oldest-1']])

        for (let run = 2; run <= runs; run++) {
          await vi.advanceTimersByTimeAsync(WRITE_DEBOUNCE_MS)
          await runSeen(run)
        }
        expect(pushed().slice(1)).toEqual([['older']])
        expect(vi.getTimerCount()).toBe(0)
      } finally {
        watch.unsubscribe()
        stop()
        engine.stop()
      }
    },
  )

  it('rests while the server refuses the slot of an accepted recording for Premium', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    await db.recordings.put(recordingRow('r1', { server_seq: 1, state: 'pending_upload' }))
    await db.recording_files.put(recordingFile('r1', { blob: new Blob(['abc']), bytes: 3 }))
    const fake = createFakeApi()
    const problem = { type: PREMIUM_REQUIRED_PROBLEM, title: 't', status: 403, detail: 'd' }
    fake.failSlot(new ApiError(403, problem))
    const slot = vi.spyOn(fake.api, 'requestUploadSlot')
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    const stop = startSyncTriggers(engine, db)
    try {
      await pollStill(() => slot.mock.calls.length).toBeGreaterThan(0)
      // A loop would go on with no timer, so real time is enough to show it.
      await drainRealTasks()
      const requests = slot.mock.calls.length
      await drainRealTasks()
      expect(slot).toHaveBeenCalledTimes(requests)
      expect(vi.getTimerCount()).toBe(0)
      expect((await db.recording_files.get('r1'))?.local_state).toBe('captured')
    } finally {
      stop()
      engine.stop()
    }
  })
})
