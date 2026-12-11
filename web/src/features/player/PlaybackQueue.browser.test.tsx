import { renderHook } from '@testing-library/react'
import { useEffect, useMemo, type ReactNode } from 'react'
import { beforeEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { PlayingRecordingsProvider } from '../../billing/PlayingRecordingsProvider'
import type { PlayingRecordings } from '../../billing/playingRecordings'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import { addToList, deleteList, moveItem, removeFromList, renameList } from '../../commands/lists'
import { deleteTune, setArchived } from '../../commands/tunes'
import { DbContext } from '../../db/DbProvider'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalList, LocalListItem, LocalRecording } from '../../db/types'
import { openTestDb } from '../../test/db'
import {
  dataProviders,
  FakeAudioElement,
  fakeEngine,
  fakePlaybackEngine,
} from '../../test/providers'
import type { SyncEngine } from '../../sync/types'
import { seeded } from '../../test/random'
import {
  entitlementRow,
  linkRow,
  oldestRecordings,
  recordingFile,
  recordingRow,
  tuneRow,
  userTuneRow,
} from '../../test/rows'
import { PlaybackQueueProvider } from './PlaybackQueueProvider'
import { readQueueContents } from './queueContents'
import type { QueueSource } from './playQueue'
import type { PlaybackEngine } from './playbackEngine'
import { PlaybackEngineContext } from './PlaybackEngineProvider'
import { NOTHING_LEFT } from './playerCopy'
import type { PlayOrigin } from './playLog'
import { PlayerProvider } from './PlayerProvider'
import { useDockItem, type DockShown } from './useDockItem'
import {
  REPEAT_KEY,
  SHUFFLE_KEY,
  usePlaybackQueue,
  useStartTune,
  type PlaybackQueue,
} from './usePlaybackQueue'
import { PlayerContext, usePlayer, type Player } from './usePlayer'
import { useRecordingTransport } from './useRecordingTransport'
import type { PlayerItem } from '../../domain/playerItem'

const AT = '2026-01-01T00:00:00.000Z'
const TUNES = ['t1', 't2', 't3'] as const

let db: CrosstuneDb
let element: FakeAudioElement
let engine: PlaybackEngine
let hook: {
  current: {
    api: PlaybackQueue
    player: Player
    playing: PlayingRecordings
    /** A play on tune 1's page, as its source rows make. */
    tunePlay: ((item?: PlayerItem) => void) | null
  }
}
let plays: { item: PlayerItem; origin: PlayOrigin | undefined }[]
/** Every call the tree made on the player, in order. */
let calls: string[]
/** The database the tree reads, which a test swaps to switch users. */
let shownDb: CrosstuneDb
/** While set, every source read waits for it. */
let hold: Promise<void> | null
/** What the tree reported. */
let analytics: ReturnType<typeof recordingAnalytics>
/** The play log's clock, which a test moves on. */
let t: number
const now = () => t
/** The recording whose transport is mounted, so a test knows the engine is on it. */
const transport = { recording: null as string | null }

/** A gate a test opens to let held source reads finish. */
function holdReads(): () => void {
  let open = () => {}
  hold = new Promise<void>((resolve) => (open = resolve))
  return () => {
    hold = null
    open()
  }
}

/** Every source read the provider has asked for, so a test can wait for a held one to finish. */
let reads: Promise<unknown>[]

function heldRead(readDb: CrosstuneDb, source: QueueSource) {
  const gate = hold
  const read = (async () => {
    if (gate) await gate
    return readQueueContents(readDb, source)
  })()
  reads.push(read)
  return read
}

/** Thursday jam: three tunes, each with one recording this device holds. */
async function seedList() {
  const row = { created_at: AT, updated_at: AT, deleted_at: null, server_seq: 0 }
  const list: LocalList = { id: 'l1', ...row, name: 'Thursday jam', position: 0 }
  for (const [index, tuneId] of TUNES.entries()) {
    await db.tunes.put(tuneRow(tuneId, `Tune ${index + 1}`))
    await db.user_tunes.put(userTuneRow(`u-${tuneId}`, tuneId))
    const recordingId = `r-${tuneId}`
    await db.recordings.put(
      recordingRow(recordingId, { tune_id: tuneId, duration_ms: 3000, source_duration_ms: 3000 }),
    )
    await db.recording_files.put(
      recordingFile(recordingId, {
        blob: new Blob(['x'], { type: 'audio/mp4' }),
        local_duration_ms: 3000,
      }),
    )
  }
  await db.lists.put(list)
  await db.list_items.bulkPut(
    TUNES.map((tuneId, position): LocalListItem => ({
      id: `i-${tuneId}`,
      ...row,
      list_id: 'l1',
      user_tune_id: `u-${tuneId}`,
      position,
    })),
  )
}

/** Session tunes: a list whose one tune has no recordings or links. */
async function seedEmptyList() {
  const row = { created_at: AT, updated_at: AT, deleted_at: null, server_seq: 0 }
  await db.tunes.put(tuneRow('t4', 'Tune 4'))
  await db.user_tunes.put(userTuneRow('u-t4', 't4'))
  await db.lists.put({ id: 'l2', ...row, name: 'Session tunes', position: 1 })
  await db.list_items.put({ id: 'i-t4', ...row, list_id: 'l2', user_tune_id: 'u-t4', position: 0 })
}

/** A recording of `tuneId` whose audio this device holds. */
async function putHeldRecording(id: string, tuneId: string, extra: Partial<LocalRecording> = {}) {
  await db.recordings.put(
    recordingRow(id, { tune_id: tuneId, duration_ms: 3000, source_duration_ms: 3000, ...extra }),
  )
  await db.recording_files.put(
    recordingFile(id, { blob: new Blob(['x'], { type: 'audio/mp4' }), local_duration_ms: 3000 }),
  )
}

/** A Spotify link of tune `tuneId`, which the player embeds. */
function spotifyLink(id: string, tuneId: string, position: number) {
  return linkRow(id, tuneId, {
    provider: 'spotify',
    provider_ref: `track:${id}`,
    url: `https://open.spotify.com/track/${id}`,
    position,
  })
}

/** Tune 1's page: its own recording, a second own one, an imported one placed ahead of both,
 * and a link. */
async function seedTunePage() {
  await putHeldRecording('r-t1-second', 't1', { position: 1 })
  await putHeldRecording('r-t1-imported', 't1', { origin: 'imported', position: -1 })
  await db.recording_links.put(spotifyLink('k1', 't1', 0))
}

const TUNE_1: QueueSource = { kind: 'tune', tuneId: 't1' }

/** Passes every call through to the real player, recording what was played and from where. */
function SpyPlayer({ children }: { children: ReactNode }) {
  const real = usePlayer()
  const spied = useMemo<Player>(
    () => ({
      ...real,
      play: (item, options) => {
        plays.push({ item, origin: options?.origin })
        calls.push(`play ${item.id}`)
        real.play(item, options)
      },
      close: () => {
        calls.push('close')
        real.close()
      },
    }),
    [real],
  )
  return <PlayerContext.Provider value={spied}>{children}</PlayerContext.Provider>
}

/** Loads the player's recording into the engine, as the bar does. */
function Loader() {
  const { shown, title } = useDockItem()
  return shown?.kind === 'recording' ? (
    <Transport key={shown.recording.id} shown={shown} title={title} />
  ) : null
}

function Transport({
  shown,
  title,
}: {
  shown: Extract<DockShown, { kind: 'recording' }>
  title: string
}) {
  useRecordingTransport({
    recording: shown.recording,
    file: shown.file,
    title,
    held: () => null,
    appliesSavedSettings: false,
  })
  const id = shown.recording.id
  useEffect(() => {
    transport.recording = id
    return () => {
      transport.recording = null
    }
  }, [id])
  return null
}

function Providers({ children }: { children: ReactNode }) {
  return (
    <DbContext.Provider value={shownDb}>
      <PlaybackEngineContext.Provider value={engine}>
        <PlayingRecordingsProvider>
          <PlayerProvider now={now}>
            <SpyPlayer>
              <PlaybackQueueProvider random={seeded(7)} read={heldRead}>
                {children}
                <Loader />
              </PlaybackQueueProvider>
            </SpyPlayer>
          </PlayerProvider>
        </PlayingRecordingsProvider>
      </PlaybackEngineContext.Provider>
    </DbContext.Provider>
  )
}

function mount(sync: Partial<SyncEngine> = {}) {
  const data = dataProviders({ db, engine: fakeEngine(sync) })
  const rendered = renderHook(
    () => ({
      api: usePlaybackQueue(),
      player: usePlayer(),
      playing: usePlayingRecordings(),
      tunePlay: useStartTune('t1'),
    }),
    {
      wrapper: ({ children }) => (
        <AnalyticsProvider client={analytics}>
          {data({ children: <Providers>{children}</Providers> })}
        </AnalyticsProvider>
      ),
    },
  )
  hook = rendered.result
  return rendered
}

const api = () => hook.current.api
const player = () => hook.current.player

const loadedId = () => player().item?.id ?? null

/** Waits for `recordingId` to load and play, so an end lands on it. */
async function playing(recordingId: string) {
  await expect.poll(loadedId).toBe(recordingId)
  await expect.poll(() => transport.recording).toBe(recordingId)
  await expect.poll(() => engine.getState().playing).toBe(true)
}

function endTune() {
  element.dispatchEvent(new Event('ended'))
}

beforeEach(async () => {
  db = openTestDb()
  element = new FakeAudioElement()
  engine = fakePlaybackEngine(element as unknown as HTMLAudioElement)
  plays = []
  calls = []
  analytics = recordingAnalytics()
  t = Date.parse(AT)
  hold = null
  reads = []
  transport.recording = null
  shownDb = db
  await seedList()
})

/** Fakes the browser's media session, so a test can press its lock-screen controls. */
function fakeMediaSession() {
  const handlers = new Map<MediaSessionAction, MediaSessionActionHandler>()
  const session = {
    metadata: null as MediaMetadata | null,
    setActionHandler: (action: MediaSessionAction, handler: MediaSessionActionHandler | null) => {
      if (handler) handlers.set(action, handler)
      else handlers.delete(action)
    },
    setPositionState: () => {},
  }
  Object.defineProperty(navigator, 'mediaSession', { value: session, configurable: true })
  onTestFinished(() => void Reflect.deleteProperty(navigator, 'mediaSession'))
  return {
    session,
    held: () => [...handlers.keys()].filter((a) => a === 'nexttrack' || a === 'previoustrack'),
    press: (action: MediaSessionAction) => handlers.get(action)?.({ action }),
  }
}

describe('PlaybackQueue', () => {
  it('plays the first tune with the list as its origin', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    expect(plays.at(-1)).toEqual({
      item: { kind: 'recording', id: 'r-t1' },
      origin: {
        context: 'list',
        listId: 'l1',
        report: { source: 'list', queue: 'playlist', trigger: 'chosen' },
      },
    })
    await expect
      .poll(() => api().active)
      .toMatchObject({
        source: { kind: 'list', listId: 'l1' },
        name: 'Thursday jam',
        position: 1,
        count: 3,
        shuffled: false,
        repeat: 'off',
      })
  })

  it('closes what was playing before it starts', async () => {
    mount()
    player().play({ kind: 'recording', id: 'r-t3' })
    await playing('r-t3')
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    expect(calls).toEqual(['play r-t3', 'close', 'play r-t1'])
  })

  it('leaves what plays alone when the list has nothing to play', async () => {
    await seedEmptyList()
    mount()
    player().play({ kind: 'recording', id: 'r-t3' })
    await playing('r-t3')
    await api().startList('l2', { shuffle: false })
    expect(calls).toEqual(['play r-t3'])
    expect(loadedId()).toBe('r-t3')
  })

  it('keeps a playing list when another list has nothing to play', async () => {
    await seedEmptyList()
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    await api().startList('l2', { shuffle: false })
    expect(api().active?.source).toEqual({ kind: 'list', listId: 'l1' })
    expect(loadedId()).toBe('r-t1')
  })

  it("plays a tune's own recording before an imported one placed ahead of it", async () => {
    await db.recordings.put(
      recordingRow('r-t1-imported', {
        tune_id: 't1',
        origin: 'imported',
        position: -1,
        duration_ms: 3000,
        source_duration_ms: 3000,
      }),
    )
    await db.recording_files.put(
      recordingFile('r-t1-imported', {
        blob: new Blob(['x'], { type: 'audio/mp4' }),
        local_duration_ms: 3000,
      }),
    )
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
  })

  it('advances when the engine ends a tune', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    endTune()
    await playing('r-t2')
    await expect.poll(() => api().active?.position).toBe(2)
  })

  it.each([
    { change: 'deleted', drop: () => deleteTune(db, 't2', { deleteRecordings: false }) },
    { change: 'archived, with archived tunes hidden,', drop: () => setArchived(db, 'u-t2', true) },
  ])('drops a tune $change before its turn from the queue', async ({ drop }) => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    await drop()
    endTune()
    await playing('r-t3')
    await expect.poll(() => api().active).toMatchObject({ position: 2, count: 2 })
  })

  it('replays the tune on a natural end with repeat one', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    api().cycleRepeat()
    await expect.poll(() => api().active?.repeat).toBe('list')
    api().cycleRepeat()
    await expect.poll(() => api().active?.repeat).toBe('one')
    const replay = vi.spyOn(element, 'play')
    endTune()
    await expect.poll(() => replay.mock.calls.length).toBe(1)
    expect(loadedId()).toBe('r-t1')
    expect(api().active?.position).toBe(1)
  })

  it('leaves the last tune paused and stops the list at the end with repeat off', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    expect(await api().jump('t3')).toBe(true)
    await playing('r-t3')
    endTune()
    await expect.poll(() => api().active).toBeNull()
    expect(loadedId()).toBe('r-t3')
    expect(engine.getState().playing).toBe(false)
  })

  it('refuses to jump to a tune the queue lacks', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    expect(await api().jump('elsewhere')).toBe(false)
    expect(loadedId()).toBe('r-t1')
  })

  it('moves to the next tune and back on request', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    api().next()
    await playing('r-t2')
    await expect.poll(() => api().active?.position).toBe(2)
    api().previous()
    await playing('r-t1')
    await expect.poll(() => api().active?.position).toBe(1)
  })

  it("writes plays the queue's next, jump, and previous end as skipped, and a restart as a replay", async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    const step = async (recordingId: string, listenMs: number) => {
      await playing(recordingId)
      t += listenMs
    }
    await step('r-t1', 2_000)
    api().next()
    await step('r-t2', 1_000)
    expect(await api().jump('t3')).toBe(true)
    await step('r-t3', 500)
    api().previous()
    await step('r-t2', 400)
    api().previous()
    await step('r-t1', 12_000)
    // At the first tune, previous restarts it.
    api().previous()
    t += 11_000
    api().end('closed')
    await expect.poll(loadedId).toBeNull()

    // A next that lands on the recording already loaded keeps its play going, unskipped.
    await db.list_items.bulkDelete(['i-t2', 'i-t3'])
    api().cycleRepeat()
    await api().startList('l1', { shuffle: false })
    await step('r-t1', 2_000)
    const replay = vi.spyOn(element, 'play')
    api().next()
    await expect.poll(() => replay.mock.calls.length).toBe(1)
    t += 12_000
    api().end('closed')

    await expect
      .poll(async () =>
        (await db.play_events.orderBy('started_at').toArray()).map((p) => [
          p.recording_id,
          p.listened_ms,
          p.skipped,
          p.repeated,
        ]),
      )
      .toEqual([
        ['r-t1', 2_000, true, false],
        ['r-t2', 1_000, true, false],
        ['r-t3', 500, true, false],
        ['r-t2', 400, true, false],
        ['r-t1', 12_000, false, false],
        ['r-t1', 11_000, false, true],
        ['r-t1', 14_000, false, false],
      ])
  })

  it('moves forward on a natural end after a step back', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    api().next()
    await playing('r-t2')
    api().previous()
    await playing('r-t1')
    endTune()
    await playing('r-t2')
  })

  it('moves forward when it passes over a tune after a step back', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    api().next()
    await playing('r-t2')
    api().previous()
    await playing('r-t1')
    await deleteTune(db, 't2', { deleteRecordings: false })
    endTune()
    await playing('r-t3')
    await expect.poll(() => api().active?.position).toBe(2)
  })

  it('ends quietly when its list is deleted while it plays', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    // With repeat on, passing over every tune would stop the list with a message.
    api().cycleRepeat()
    await expect.poll(() => api().active?.repeat).toBe('list')
    await deleteList(db, 'l1')
    endTune()
    await expect.poll(() => api().active).toBeNull()
    expect(loadedId()).toBe('r-t1')
    expect(engine.getState().playing).toBe(false)
  })

  it('detaches when a catalog row plays something else', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    player().play({ kind: 'recording', id: 'r-t3' }, { origin: { context: 'row' } })
    await expect.poll(() => api().active).toBeNull()
    await playing('r-t3')
  })

  it('detaches when another surface plays the same recording', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    player().play({ kind: 'recording', id: 'r-t1' }, { origin: { context: 'row' } })
    await expect.poll(() => api().active).toBeNull()
  })

  it('detaches when the player closes', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    player().close()
    await expect.poll(() => api().active).toBeNull()
  })

  it('stops with a message when every remaining tune fails', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    const refuse = vi.spyOn(element, 'play').mockRejectedValue(new Error('refused'))
    endTune()
    await expect.poll(() => api().endMessage).toBe(NOTHING_LEFT)
    await expect.poll(() => player().item).toBeNull()
    // Both later tunes were tried before the list gave up.
    expect(refuse.mock.calls.length).toBeGreaterThanOrEqual(2)
    expect(api().active).toBeNull()
    api().end('closed')
    await expect.poll(() => api().endMessage).toBeNull()
  })

  it('keeps shuffle and repeat through a remount', async () => {
    const first = mount()
    await api().startList('l1', { shuffle: true })
    await expect.poll(() => api().active?.shuffled).toBe(true)
    api().cycleRepeat()
    await expect.poll(() => api().active?.repeat).toBe('list')
    expect(localStorage.getItem(SHUFFLE_KEY)).toBe('true')
    expect(localStorage.getItem(REPEAT_KEY)).toBe('list')
    first.unmount()

    mount()
    await api().startList('l1')
    await expect.poll(() => api().active).toMatchObject({ shuffled: true, repeat: 'list' })
  })

  it('writes shuffle off when the list plays in order', async () => {
    mount()
    await api().startList('l1', { shuffle: true })
    await expect.poll(() => api().active?.shuffled).toBe(true)
    await api().startList('l1', { shuffle: false })
    await expect.poll(() => api().active?.shuffled).toBe(false)
    expect(localStorage.getItem(SHUFFLE_KEY)).toBe('false')
    api().toggleShuffle()
    await expect.poll(() => api().active?.shuffled).toBe(true)
    expect(localStorage.getItem(SHUFFLE_KEY)).toBe('true')
  })

  it('gives way to a play elsewhere while it reads the list', async () => {
    mount()
    const open = holdReads()
    const started = api().startList('l1', { shuffle: false })
    player().play({ kind: 'recording', id: 'r-t3' }, { origin: { context: 'row' } })
    await expect.poll(loadedId).toBe('r-t3')
    open()
    await started
    expect(api().active).toBeNull()
    expect(loadedId()).toBe('r-t3')
    expect(calls).not.toContain('play r-t1')
  })

  it('is settled only while the player holds the tune the queue is on', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    await expect.poll(() => api().active?.settled).toBe(true)
    const open = holdReads()
    api().next()
    await expect.poll(() => api().active?.settled).toBe(false)
    open()
    await playing('r-t2')
    await expect.poll(() => api().active?.settled).toBe(true)
  })

  it('moves twice for two quick nexts', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    const open = holdReads()
    api().next()
    api().next()
    await expect.poll(() => api().active?.position).toBe(3)
    open()
    await playing('r-t3')
    expect(calls).not.toContain('play r-t2')
  })

  it('keeps a shuffle chosen while a turn is pending', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    const open = holdReads()
    api().next()
    api().toggleShuffle()
    await expect.poll(() => api().active?.shuffled).toBe(true)
    open()
    await playing('r-t2')
    expect(api().active).toMatchObject({ shuffled: true, position: 2 })
    expect(localStorage.getItem(SHUFFLE_KEY)).toBe('true')
  })

  it('lets a natural end during a pending jump go by', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    const open = holdReads()
    expect(await api().jump('t3')).toBe(true)
    endTune()
    open()
    await playing('r-t3')
    await expect.poll(() => api().active?.position).toBe(3)
    expect(calls).not.toContain('play r-t2')
  })

  it('does not hold a refusal from the tune before against the new one', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    let refuse: (reason: Error) => void = () => {}
    const late = new Promise<void>((_, reject) => (refuse = reject))
    late.catch(() => {})
    // The next play starts, then is refused only after the tune after it has loaded.
    vi.spyOn(element, 'play').mockImplementationOnce(() => {
      element.paused = false
      element.dispatchEvent(new Event('play'))
      return late
    })
    void api().jump('t1')
    await playing('r-t1')
    endTune()
    await playing('r-t2')
    refuse(new Error('aborted'))
    await late.catch(() => {})
    await Promise.resolve()
    expect(engine.getState().failed).toBe(false)
    expect(loadedId()).toBe('r-t2')
    expect(api().active?.position).toBe(2)
  })

  it('passes over a tune whose audio cannot be fetched', async () => {
    await db.recording_files.delete('r-t2')
    mount({ download: async () => null })
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    endTune()
    await playing('r-t3')
    expect(calls).toContain('play r-t2')
    expect(api().active).toMatchObject({ position: 3 })
  })

  it('stops with a message when every remaining tune cannot be fetched', async () => {
    await db.recording_files.bulkDelete(['r-t2', 'r-t3'])
    mount({ download: async () => null })
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    endTune()
    await expect.poll(() => api().endMessage).toBe(NOTHING_LEFT)
    await expect.poll(() => player().item).toBeNull()
  })

  it('ends as usual when only passed-over tunes are left', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    await deleteTune(db, 't2', { deleteRecordings: false })
    await setArchived(db, 'u-t3', true)
    endTune()
    await expect.poll(() => api().active).toBeNull()
    expect(loadedId()).toBe('r-t1')
    expect(engine.getState().playing).toBe(false)
  })

  it('drops a stopped list when the user switches', async () => {
    const rendered = mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    vi.spyOn(element, 'play').mockRejectedValue(new Error('refused'))
    endTune()
    await expect.poll(() => api().endMessage).toBe(NOTHING_LEFT)
    shownDb = openTestDb()
    rendered.rerender()
    await expect.poll(() => api().active).toBeNull()
  })

  it('plays nothing once unmounted mid-read', async () => {
    const rendered = mount()
    const open = holdReads()
    const started = api().startList('l1', { shuffle: false })
    rendered.unmount()
    open()
    await started
    expect(calls).not.toContain('play r-t1')
  })

  it('drops a start whose read outlives a user switch', async () => {
    const rendered = mount()
    const open = holdReads()
    const started = api().startList('l1', { shuffle: false })
    shownDb = openTestDb()
    rendered.rerender()
    open()
    await started
    expect(api().active).toBeNull()
    expect(calls).not.toContain('play r-t1')
  })

  it('drops a start whose database closes for a user switch mid-read', async () => {
    const rendered = mount()
    const open = holdReads()
    const started = api().startList('l1', { shuffle: false })
    shownDb = openTestDb()
    rendered.rerender()
    db.close()
    open()
    await started
    expect(api().active).toBeNull()
    expect(calls).not.toContain('play r-t1')
  })

  it('drops a start whose read outlives an end', async () => {
    mount()
    const open = holdReads()
    const started = api().startList('l1', { shuffle: false })
    api().end('closed')
    open()
    await started
    expect(api().active).toBeNull()
    expect(calls).not.toContain('play r-t1')
  })

  it('keeps a shuffle turned off when a step back finds nothing', async () => {
    mount()
    await api().startList('l1', { shuffle: true })
    await expect.poll(() => api().active?.shuffled).toBe(true)
    expect(await api().jump('t3')).toBe(true)
    await playing('r-t3')
    api().toggleShuffle()
    await expect.poll(() => api().active).toMatchObject({ shuffled: false, position: 3 })
    await deleteTune(db, 't1', { deleteRecordings: false })
    await deleteTune(db, 't2', { deleteRecordings: false })
    const seek = vi.spyOn(engine, 'seek')
    api().previous()
    await expect.poll(() => seek.mock.calls.length).toBe(1)
    await expect.poll(() => api().active).toMatchObject({ shuffled: false, position: 1, count: 1 })
    expect(loadedId()).toBe('r-t3')
  })

  it('stops for a next past the end while a turn to the last tune is pending', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    const open = holdReads()
    expect(await api().jump('t3')).toBe(true)
    api().next()
    await expect.poll(() => api().active).toBeNull()
    expect(engine.getState().playing).toBe(false)
    open()
    await Promise.all(reads)
    expect(calls).not.toContain('play r-t3')
    expect(loadedId()).toBe('r-t1')
  })

  it('reports each list play with the trigger that started it: auto advance, skip, previous, or a jump as a tap', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    t += 3_000
    endTune()
    await playing('r-t2')
    t += 2_000
    api().next()
    await playing('r-t3')
    t += 1_000
    api().previous()
    await playing('r-t2')
    t += 1_000
    expect(await api().jump('t1')).toBe(true)
    await playing('r-t1')
    t += 1_000
    player().close()

    const played = (recordingId: string, trigger: string, endedBy: string) => ({
      name: 'playback_ended',
      props: expect.objectContaining({
        source: 'list',
        queue: 'playlist',
        trigger,
        ended_by: endedBy,
        recording_id: recordingId,
        tune_id: recordingId.slice(2),
        list_id: 'l1',
      }),
    })
    await expect
      .poll(() => analytics.sends().filter((send) => send.name === 'playback_ended'))
      .toEqual([
        played('r-t1', 'chosen', 'finished'),
        played('r-t2', 'auto_advance', 'skipped'),
        played('r-t3', 'skip', 'skipped'),
        played('r-t2', 'previous', 'skipped'),
        played('r-t1', 'chosen', 'closed'),
      ])
  })

  it("reports a previous that restarts the tune as the next play's trigger", async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    t += 12_000
    api().previous()
    t += 1_000
    player().close()

    await expect
      .poll(() =>
        analytics
          .sends()
          .filter((send) => send.name === 'playback_ended')
          .map((send) => {
            const props = send.props as { trigger: string; ended_by: string }
            return [props.trigger, props.ended_by]
          }),
      )
      .toEqual([
        ['chosen', 'skipped'],
        ['previous', 'closed'],
      ])
  })

  it.each([
    [
      'the last tune ends',
      'finished',
      async () => {
        expect(await api().jump('t3')).toBe(true)
        await playing('r-t3')
        endTune()
      },
    ],
    ['the player closes', 'closed', async () => player().close()],
    ['the queue is ended as closed', 'closed', async () => api().end('closed')],
    ['a recording replaces it', 'replaced', async () => api().end('replaced')],
    [
      'another list starts',
      'replaced',
      async () => {
        await api().startList('l1', { shuffle: false })
      },
    ],
  ] as const)('sends playlist_ended when %s', async (_, endedBy, end) => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    await end()

    await expect
      .poll(() => analytics.sends().filter((send) => send.name === 'playlist_ended'))
      .toEqual([
        {
          name: 'playlist_ended',
          props: { ended_by: endedBy, count_bucket: '1-9', list_id: 'l1' },
        },
      ])
  })

  it.each([
    ['its bar is closed', () => api().end('closed')],
    ['another list starts', () => api().startList('l1', { shuffle: false })],
  ])(
    'sends playlist_ended once, as finished, when a list stops with nothing left and %s',
    async (_, after) => {
      await db.recording_files.bulkDelete(['r-t2', 'r-t3'])
      mount({ download: async () => null })
      await api().startList('l1', { shuffle: false })
      await playing('r-t1')
      api().next()
      await expect.poll(() => api().endMessage).toBe(NOTHING_LEFT)
      const ended = () => analytics.sends().filter((send) => send.name === 'playlist_ended')
      const finished = {
        name: 'playlist_ended',
        props: { ended_by: 'finished', count_bucket: '1-9', list_id: 'l1' },
      }
      await expect.poll(ended).toEqual([finished])
      await after()
      await expect.poll(() => api().endMessage).toBeNull()
      expect(ended()).toEqual([finished])
    },
  )

  it('pairs playlist_started and playlist_ended for a list where no tune plays', async () => {
    await db.recording_files.bulkDelete(['r-t1', 'r-t2', 'r-t3'])
    mount({ download: async () => null })
    await api().startList('l1', { shuffle: false })
    await expect.poll(() => api().endMessage).toBe(NOTHING_LEFT)
    api().end('closed')
    await expect.poll(() => api().active).toBeNull()
    const sent = (name: string) => analytics.sends().filter((send) => send.name === name)
    expect(sent('playlist_started')).toHaveLength(1)
    expect(sent('playlist_ended')).toEqual([
      {
        name: 'playlist_ended',
        props: { ended_by: 'finished', count_bucket: '0', list_id: 'l1' },
      },
    ])
  })

  /** Grows Thursday jam to twelve tunes, `t1` to `t12`, each with a recording to play. */
  async function growListToTwelve() {
    const row = { created_at: AT, updated_at: AT, deleted_at: null, server_seq: 0 }
    for (let n = 4; n <= 12; n++) {
      await db.tunes.put(tuneRow(`t${n}`, `Tune ${n}`))
      await db.user_tunes.put(userTuneRow(`u-t${n}`, `t${n}`))
      await putHeldRecording(`r-t${n}`, `t${n}`)
      await db.list_items.put({
        id: `i-t${n}`,
        ...row,
        list_id: 'l1',
        user_tune_id: `u-t${n}`,
        position: n - 1,
      })
    }
  }

  it.each([
    [
      'a start at the eleventh tune',
      async () => {
        await api().startList('l1', { shuffle: false, at: 't11' })
        await playing('r-t11')
      },
      '1-9',
    ],
    [
      'a jump from the first tune to the eleventh',
      async () => {
        await api().startList('l1', { shuffle: false })
        await playing('r-t1')
        expect(await api().jump('t11')).toBe(true)
        await playing('r-t11')
      },
      '1-9',
    ],
    [
      'nine tunes played',
      async () => {
        await api().startList('l1', { shuffle: false })
        for (let n = 1; n <= 9; n++) {
          await playing(`r-t${n}`)
          if (n < 9) endTune()
        }
      },
      '1-9',
    ],
    [
      'ten tunes played',
      async () => {
        await api().startList('l1', { shuffle: false })
        for (let n = 1; n <= 10; n++) {
          await playing(`r-t${n}`)
          if (n < 10) endTune()
        }
      },
      '10-49',
    ],
  ] as const)('counts the tunes %s played in playlist_ended', async (_, play, bucket) => {
    await growListToTwelve()
    mount()
    await play()
    player().close()

    await expect
      .poll(() => analytics.sends().filter((send) => send.name === 'playlist_ended'))
      .toEqual([
        {
          name: 'playlist_ended',
          props: { ended_by: 'closed', count_bucket: bucket, list_id: 'l1' },
        },
      ])
  })

  it('sends no playlist_ended for a tune page queue', async () => {
    await seedTunePage()
    mount()
    await api().startTune('t1')
    await playing('r-t1')
    api().end('closed')
    await expect.poll(() => api().active).toBeNull()
    expect(analytics.sends().filter((send) => send.name === 'playlist_ended')).toEqual([])
  })

  it('sends shuffle_changed and repeat_changed while a list plays', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    api().toggleShuffle()
    api().cycleRepeat()
    await expect.poll(() => api().active?.repeat).toBe('list')

    expect(
      analytics
        .sends()
        .filter((send) => send.name === 'shuffle_changed' || send.name === 'repeat_changed'),
    ).toEqual([
      { name: 'shuffle_changed', props: { shuffle: true, queue: 'playlist' } },
      { name: 'repeat_changed', props: { repeat: 'list', queue: 'playlist' } },
    ])
  })

  it('sends no shuffle_changed or repeat_changed with no list playing', async () => {
    mount()
    api().toggleShuffle()
    api().cycleRepeat()
    expect(analytics.sends().map((send) => send.name)).toEqual([])
  })

  it('a replay under repeat one reports as an auto advance', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    api().cycleRepeat()
    await expect.poll(() => api().active?.repeat).toBe('list')
    api().cycleRepeat()
    await expect.poll(() => api().active?.repeat).toBe('one')
    t += 3_000
    const replay = vi.spyOn(element, 'play')
    endTune()
    await expect.poll(() => replay.mock.calls.length).toBe(1)
    t += 1_000
    player().close()

    await expect
      .poll(() =>
        analytics
          .sends()
          .filter((send) => send.name === 'playback_ended')
          .map((send) => (send.props as { trigger: string }).trigger),
      )
      .toEqual(['chosen', 'auto_advance'])
  })

  it('a repeat-one replay after a user switch is written as repeated, its first play finished', async () => {
    const rendered = mount()
    db = openTestDb()
    await seedList()
    shownDb = db
    rendered.rerender()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    api().cycleRepeat()
    await expect.poll(() => api().active?.repeat).toBe('list')
    api().cycleRepeat()
    await expect.poll(() => api().active?.repeat).toBe('one')
    t += 3_000
    const replay = vi.spyOn(element, 'play')
    endTune()
    await expect.poll(() => replay.mock.calls.length).toBe(1)
    t += 12_000
    player().close()

    await expect
      .poll(async () =>
        (await db.play_events.orderBy('started_at').toArray()).map((p) => [
          p.recording_id,
          p.skipped,
          p.repeated,
        ]),
      )
      .toEqual([
        ['r-t1', false, false],
        ['r-t1', false, true],
      ])
    await expect
      .poll(() =>
        analytics
          .sends()
          .filter((send) => send.name === 'playback_ended')
          .map((send) => (send.props as { ended_by: string }).ended_by),
      )
      .toEqual(['finished', 'closed'])
  })

  it('a one-tune list replaying under repeat list reports as a playlist auto advance', async () => {
    await db.list_items.bulkDelete(['i-t2', 'i-t3'])
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    await expect.poll(() => api().active?.count).toBe(1)
    api().cycleRepeat()
    await expect.poll(() => api().active?.repeat).toBe('list')
    t += 3_000
    const replay = vi.spyOn(element, 'play')
    endTune()
    await expect.poll(() => replay.mock.calls.length).toBe(1)
    t += 1_000
    player().close()

    await expect
      .poll(() =>
        analytics
          .sends()
          .filter((send) => send.name === 'playback_ended')
          .map((send) => {
            const { source, queue, trigger } = send.props as Record<string, string>
            return { source, queue, trigger }
          }),
      )
      .toEqual([
        { source: 'list', queue: 'playlist', trigger: 'chosen' },
        { source: 'list', queue: 'playlist', trigger: 'auto_advance' },
      ])
  })

  it('replays its one tune under repeat list after the recording loses its place', async () => {
    await db.list_items.bulkDelete(['i-t2', 'i-t3'])
    await db.recordings.bulkPut(oldestRecordings(4))
    await db.entitlements.put(entitlementRow())
    localStorage.setItem(REPEAT_KEY, 'list')
    mount()
    await expect.poll(() => hook.current.playing.limit).toBe(5)
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    await db.recordings.bulkPut(oldestRecordings())
    await expect.poll(() => hook.current.playing.plays('r-t1')).toBe(false)
    const replay = vi.spyOn(element, 'play')
    endTune()
    await expect.poll(() => replay.mock.calls.length).toBe(1)
    expect(loadedId()).toBe('r-t1')
    expect(api().endMessage).toBeNull()
  })

  it.each([
    {
      dropped: 'its recording when Premium ends',
      drop: () => db.entitlements.put(entitlementRow()),
    },
    {
      dropped: 'its recording when another device deletes it',
      drop: () => db.recordings.update('r-t1', { deleted_at: AT, server_seq: 1 }),
    },
  ])('a paused list stays paused as it loses $dropped', async ({ drop }) => {
    await db.recordings.bulkPut(oldestRecordings())
    await db.entitlements.put(entitlementRow({ premium_source: 'comp' }))
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    engine.pause()
    await expect.poll(() => engine.getState().playing).toBe(false)
    const play = vi.spyOn(element, 'play')
    const played = plays.length

    await drop()
    await expect.poll(loadedId).toBeNull()
    await expect.poll(() => transport.recording).toBeNull()
    await expect.poll(() => api().active).toBeNull()
    expect(plays).toHaveLength(played)
    expect(play).not.toHaveBeenCalled()
  })

  it('playlist_started maps repeat one to tune, once the first tune loads', async () => {
    localStorage.setItem(REPEAT_KEY, 'one')
    mount()
    await api().startList('l1', { shuffle: true })
    await expect.poll(loadedId).not.toBeNull()
    const first = loadedId()!
    await playing(first)
    api().next()
    await expect.poll(loadedId).not.toBe(first)
    await playing(loadedId()!)

    expect(analytics.sends().filter((send) => send.name === 'playlist_started')).toEqual([
      {
        name: 'playlist_started',
        props: { shuffle: true, repeat: 'tune', count_bucket: '1-9', list_id: 'l1' },
      },
    ])
  })

  it('a dock Play after the list ends on its last tune reports from the player', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    expect(await api().jump('t3')).toBe(true)
    await playing('r-t3')
    t += 3_000
    endTune()
    await expect.poll(() => api().active).toBeNull()
    engine.play()
    await expect.poll(() => engine.getState().playing).toBe(true)
    t += 2_000
    player().close()

    const reports = () =>
      analytics
        .sends()
        .filter((send) => (send.props as { recording_id?: string }).recording_id === 'r-t3')
        .map((send) => send.props)
    await expect.poll(reports).toEqual([
      expect.objectContaining({
        source: 'list',
        queue: 'playlist',
        trigger: 'chosen',
        ended_by: 'finished',
        list_id: 'l1',
      }),
      expect.not.objectContaining({ list_id: expect.anything() }),
    ])
    expect(reports()[1]).toMatchObject({
      source: 'player',
      queue: 'single',
      trigger: 'chosen',
      ended_by: 'closed',
    })
  })
  it('startTune plays the tune page sources in page order', async () => {
    await seedTunePage()
    mount()
    await api().startTune('t1')
    await playing('r-t1')
    expect(plays.at(-1)).toEqual({
      item: { kind: 'recording', id: 'r-t1' },
      origin: {
        context: 'tune',
        tuneId: 't1',
        report: { source: 'tune', queue: 'tune', trigger: 'chosen' },
      },
    })
    await expect
      .poll(() => api().active)
      .toMatchObject({
        source: TUNE_1,
        name: 'Tune 1',
        key: 'recording:r-t1',
        position: 1,
        count: 4,
      })
    endTune()
    await playing('r-t1-second')
    endTune()
    await playing('r-t1-imported')
    endTune()
    await expect.poll(() => player().item).toEqual({ kind: 'link', id: 'k1' })
    await expect.poll(() => api().active).toMatchObject({ key: 'link:k1', position: 4 })
  })

  it("a tune page play of a queued source moves the tune's queue to it", async () => {
    await seedTunePage()
    mount()
    await api().startTune('t1')
    await playing('r-t1')
    t += 5_000
    const before = calls.length
    hook.current.tunePlay!({ kind: 'recording', id: 'r-t1-imported' })
    await playing('r-t1-imported')
    // The run goes on where it was: no close, no fresh start.
    expect(calls.slice(before)).toEqual(['play r-t1-imported'])
    await expect.poll(() => api().active).toMatchObject({ source: TUNE_1, position: 3 })
    expect(plays.at(-1)?.origin?.report?.trigger).toBe('chosen')
    await expect
      .poll(async () =>
        (await db.play_events.toArray()).map((p) => [p.recording_id, p.listened_ms, p.skipped]),
      )
      .toEqual([['r-t1', 5_000, true]])
  })

  it('startTune plays a tapped source the queue cannot play alone', async () => {
    await db.recording_links.put(linkRow('k-other', 't1'))
    mount()
    await api().startTune('t1', { at: 'link:k-other' })
    await expect.poll(() => plays.at(-1)?.item).toEqual({ kind: 'link', id: 'k-other' })
    expect(api().active).toBeNull()
  })

  it('a list edit during play changes what plays next', async () => {
    await db.tunes.put(tuneRow('t4', 'Tune 4'))
    await db.user_tunes.put(userTuneRow('u-t4', 't4'))
    await putHeldRecording('r-t4', 't4')
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')

    endTune()
    await playing('r-t2')

    // Tune 1 moves to the end, so it plays after Tune 3 where the list would have stopped.
    await moveItem(db, 'l1', 'i-t1', 'i-t3')
    await expect.poll(() => api().active?.position).toBe(1)
    endTune()
    await playing('r-t3')

    await addToList(db, 'l1', 'u-t4')
    await expect.poll(() => api().active?.count).toBe(4)

    // The playing tune plays on, counted where it was, until the queue moves past it.
    await removeFromList(db, 'i-t3')
    await expect.poll(() => api().active).toMatchObject({ key: 't3', position: 2, count: 4 })
    expect(loadedId()).toBe('r-t3')
    endTune()
    await playing('r-t1')
    await expect.poll(() => api().active).toMatchObject({ position: 2, count: 3 })
    endTune()
    await playing('r-t4')
    await expect.poll(() => api().active).toMatchObject({ position: 3, count: 3 })
  })

  it('a tune source has no shuffle or repeat', async () => {
    localStorage.setItem(SHUFFLE_KEY, 'true')
    localStorage.setItem(REPEAT_KEY, 'list')
    await putHeldRecording('r-t1-second', 't1', { position: 1 })
    mount()
    await api().startTune('t1')
    await playing('r-t1')
    api().toggleShuffle()
    api().cycleRepeat()
    await expect
      .poll(() => api().active)
      .toMatchObject({
        key: 'recording:r-t1',
        shuffled: false,
        repeat: 'off',
      })
    expect(localStorage.getItem(SHUFFLE_KEY)).toBe('true')
    expect(localStorage.getItem(REPEAT_KEY)).toBe('list')
  })

  it('a tune queue stops on its last source, paused, even with repeat list chosen', async () => {
    localStorage.setItem(REPEAT_KEY, 'list')
    await putHeldRecording('r-t1-second', 't1', { position: 1 })
    mount()
    await api().startTune('t1')
    await playing('r-t1')
    endTune()
    await playing('r-t1-second')
    endTune()
    await expect.poll(() => api().active).toBeNull()
    expect(loadedId()).toBe('r-t1-second')
    expect(engine.getState().playing).toBe(false)
  })

  it('a link in a tune queue waits for next, and previous goes back one', async () => {
    await db.recording_links.bulkPut([spotifyLink('k1', 't1', 0), spotifyLink('k2', 't1', 1)])
    mount()
    await api().startTune('t1', { at: 'link:k1' })
    await expect.poll(loadedId).toBe('k1')
    await expect.poll(() => api().active).toMatchObject({ key: 'link:k1', position: 2, count: 3 })
    endTune()
    await expect.poll(() => api().active?.settled).toBe(true)
    expect(loadedId()).toBe('k1')
    api().next()
    await expect.poll(loadedId).toBe('k2')
    await expect.poll(() => api().active?.settled).toBe(true)
    // An embed's position is the service's own, so previous never restarts it: it goes back.
    api().previous()
    await expect.poll(loadedId).toBe('k1')
    await expect.poll(() => api().active).toMatchObject({ key: 'link:k1', position: 2 })
  })

  it('previous at the first source leaves a playing embed as it is', async () => {
    await db.recording_links.put(spotifyLink('k1', 't1', 0))
    await db.recordings.update('r-t1', { deleted_at: AT, server_seq: 1 })
    mount()
    await api().startTune('t1')
    await expect.poll(loadedId).toBe('k1')
    await expect.poll(() => api().active?.settled).toBe(true)
    const seek = vi.spyOn(engine, 'seek')
    const played = plays.length
    api().previous()
    await expect.poll(() => api().active).toMatchObject({ key: 'link:k1', position: 1 })
    expect(seek).not.toHaveBeenCalled()
    expect(plays).toHaveLength(played)
    expect(loadedId()).toBe('k1')
  })

  it('keeps a tune it cannot reach in the queue and passes over it at its turn', async () => {
    mount()
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    // Tune 2's audio is neither held here nor on the server.
    await db.recordings.update('r-t2', { state: 'pending_upload' })
    await db.recording_files.delete('r-t2')
    // A rename shows once the queue has followed the list as it is now.
    await renameList(db, 'l1', 'Friday jam')
    await expect.poll(() => api().active).toMatchObject({ name: 'Friday jam', count: 3 })
    endTune()
    await playing('r-t3')
    await expect.poll(() => api().active).toMatchObject({ position: 3, count: 3 })
  })

  it('a skip that runs out of tunes marks no later play skipped', async () => {
    await db.recording_files.bulkDelete(['r-t2', 'r-t3'])
    mount({ download: async () => null })
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    t += 2_000
    api().next()
    await expect.poll(() => api().endMessage).toBe(NOTHING_LEFT)
    api().end('closed')
    await api().startList('l1', { shuffle: false })
    await playing('r-t1')
    t += 12_000
    api().end('closed')
    await expect
      .poll(async () =>
        (await db.play_events.orderBy('started_at').toArray()).map((p) => [
          p.recording_id,
          p.listened_ms,
          p.skipped,
        ]),
      )
      .toEqual([
        ['r-t1', 2_000, true],
        ['r-t1', 12_000, false],
      ])
  })

  describe('media session', () => {
    it('nexttrack moves the queue while an embed plays', async () => {
      const media = fakeMediaSession()
      await db.recording_links.bulkPut([spotifyLink('k1', 't1', 0), spotifyLink('k2', 't1', 1)])
      mount()
      await api().startTune('t1', { at: 'link:k1' })
      await expect.poll(loadedId).toBe('k1')
      await expect.poll(() => api().active?.settled).toBe(true)
      media.press('nexttrack')
      await expect.poll(loadedId).toBe('k2')
      media.press('previoustrack')
      await expect.poll(loadedId).toBe('k1')
    })

    it('nexttrack marks the play it ends system controlled', async () => {
      const media = fakeMediaSession()
      mount()
      await api().startList('l1', { shuffle: false })
      await playing('r-t1')
      await expect.poll(() => media.held()).toContain('nexttrack')
      t += 2_000
      media.press('nexttrack')
      await playing('r-t2')
      t += 2_000
      player().close()

      await expect
        .poll(() =>
          analytics
            .sends()
            .filter((send) => send.name === 'playback_ended')
            .map((send) => {
              const { recording_id, system_controlled } = send.props as Record<string, unknown>
              return [recording_id, system_controlled]
            }),
        )
        .toEqual([
          ['r-t1', true],
          ['r-t2', false],
        ])
    })

    it('previoustrack at the first embed leaves it playing', async () => {
      const media = fakeMediaSession()
      await db.recording_links.put(spotifyLink('k1', 't1', 0))
      await db.recordings.update('r-t1', { deleted_at: AT, server_seq: 1 })
      mount()
      await api().startTune('t1')
      await expect.poll(() => api().active?.settled).toBe(true)
      const played = plays.length
      media.press('previoustrack')
      await expect.poll(() => api().active).toMatchObject({ key: 'link:k1', position: 1 })
      expect(plays).toHaveLength(played)
      expect(loadedId()).toBe('k1')
    })

    it('shows the source name as the artist, and keeps it when a tune loads', async () => {
      const media = fakeMediaSession()
      mount()
      await api().startList('l1', { shuffle: false })
      await playing('r-t1')
      await expect.poll(() => media.session.metadata?.artist).toBe('Thursday jam')
      api().next()
      await playing('r-t2')
      await expect.poll(() => media.session.metadata?.artist).toBe('Thursday jam')
    })

    it('registers each handler only while the queue can go that way, and clears them when it ends', async () => {
      const media = fakeMediaSession()
      mount()
      expect(media.held()).toEqual([])
      await api().startList('l1', { shuffle: false })
      await playing('r-t1')
      await expect.poll(() => media.held().sort()).toEqual(['nexttrack', 'previoustrack'])
      api().end('closed')
      await expect.poll(() => media.held()).toEqual([])
    })
  })
})
