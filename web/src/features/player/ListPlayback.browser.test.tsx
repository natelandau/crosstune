import { renderHook } from '@testing-library/react'
import { useEffect, useMemo, type ReactNode } from 'react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { PlayingRecordingsProvider } from '../../billing/PlayingRecordingsProvider'
import type { PlayingRecordings } from '../../billing/playingRecordings'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import { deleteList } from '../../commands/lists'
import { deleteTune, setArchived } from '../../commands/tunes'
import { DbContext } from '../../db/DbProvider'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalList, LocalListItem } from '../../db/types'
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
  oldestRecordings,
  recordingFile,
  recordingRow,
  tuneRow,
  userTuneRow,
} from '../../test/rows'
import { ListPlaybackProvider } from './ListPlaybackProvider'
import { readPlaylist } from './readPlaylist'
import type { PlaybackEngine } from './playbackEngine'
import { PlaybackEngineContext } from './PlaybackEngineProvider'
import { NOTHING_LEFT } from './playerCopy'
import type { PlayOrigin } from './playLog'
import { PlayerProvider } from './PlayerProvider'
import { useDockItem, type DockShown } from './useDockItem'
import { REPEAT_KEY, SHUFFLE_KEY, useListPlayback, type ListPlayback } from './useListPlayback'
import { PlayerContext, usePlayer, type Player } from './usePlayer'
import { useRecordingTransport } from './useRecordingTransport'
import type { PlayerItem } from '../../domain/playerItem'

const AT = '2026-01-01T00:00:00.000Z'
const TUNES = ['t1', 't2', 't3'] as const

let db: CrosstuneDb
let element: FakeAudioElement
let engine: PlaybackEngine
let hook: { current: { api: ListPlayback; player: Player; playing: PlayingRecordings } }
let plays: { item: PlayerItem; origin: PlayOrigin | undefined }[]
/** Every call the tree made on the player, in order. */
let calls: string[]
/** The database the tree reads, which a test swaps to switch users. */
let shownDb: CrosstuneDb
/** While set, every list read waits for it. */
let hold: Promise<void> | null
/** What the tree reported. */
let analytics: ReturnType<typeof recordingAnalytics>
/** The play log's clock, which a test moves on. */
let t: number
const now = () => t
/** The recording whose transport is mounted, so a test knows the engine is on it. */
const transport = { recording: null as string | null }

/** A gate a test opens to let held list reads finish. */
function holdReads(): () => void {
  let open = () => {}
  hold = new Promise<void>((resolve) => (open = resolve))
  return () => {
    hold = null
    open()
  }
}

/** Every list read the provider has asked for, so a test can wait for a held one to finish. */
let reads: Promise<unknown>[]

function heldRead(readDb: CrosstuneDb, listId: string) {
  const gate = hold
  const read = (async () => {
    if (gate) await gate
    return readPlaylist(readDb, listId)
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
  useRecordingTransport({ recording: shown.recording, file: shown.file, title, held: () => null })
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
              <ListPlaybackProvider random={seeded(7)} read={heldRead}>
                {children}
                <Loader />
              </ListPlaybackProvider>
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
    () => ({ api: useListPlayback(), player: usePlayer(), playing: usePlayingRecordings() }),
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

describe('ListPlayback', () => {
  it('plays the first tune with the list as its origin', async () => {
    mount()
    await api().start('l1', { shuffle: false })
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
        listId: 'l1',
        listName: 'Thursday jam',
        position: 1,
        count: 3,
        shuffled: false,
        repeat: 'off',
        message: null,
      })
  })

  it('closes what was playing before it starts', async () => {
    mount()
    player().play({ kind: 'recording', id: 'r-t3' })
    await playing('r-t3')
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    expect(calls).toEqual(['play r-t3', 'close', 'play r-t1'])
  })

  it('leaves what plays alone when the list has nothing to play', async () => {
    await seedEmptyList()
    mount()
    player().play({ kind: 'recording', id: 'r-t3' })
    await playing('r-t3')
    await api().start('l2', { shuffle: false })
    expect(calls).toEqual(['play r-t3'])
    expect(loadedId()).toBe('r-t3')
  })

  it('keeps a playing list when another list has nothing to play', async () => {
    await seedEmptyList()
    mount()
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    await api().start('l2', { shuffle: false })
    expect(api().active?.listId).toBe('l1')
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
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
  })

  it('advances when the engine ends a tune', async () => {
    mount()
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    endTune()
    await playing('r-t2')
    await expect.poll(() => api().active?.position).toBe(2)
  })

  it('passes over a tune deleted before its turn and still counts it', async () => {
    mount()
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    await deleteTune(db, 't2', { deleteRecordings: false })
    endTune()
    await playing('r-t3')
    await expect.poll(() => api().active).toMatchObject({ position: 3, count: 3, message: null })
  })

  it('passes over a tune archived while archived tunes are hidden', async () => {
    mount()
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    await setArchived(db, 'u-t2', true)
    endTune()
    await playing('r-t3')
    await expect.poll(() => api().active).toMatchObject({ position: 3, count: 3, message: null })
  })

  it('replays the tune on a natural end with repeat one', async () => {
    mount()
    await api().start('l1', { shuffle: false })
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
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    expect(api().jump('t3')).toBe(true)
    await playing('r-t3')
    endTune()
    await expect.poll(() => api().active).toBeNull()
    expect(loadedId()).toBe('r-t3')
    expect(engine.getState().playing).toBe(false)
  })

  it('refuses to jump to a tune the queue lacks', async () => {
    mount()
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    expect(api().jump('elsewhere')).toBe(false)
    expect(loadedId()).toBe('r-t1')
  })

  it('moves to the next tune and back on request', async () => {
    mount()
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    api().next()
    await playing('r-t2')
    await expect.poll(() => api().active?.position).toBe(2)
    api().previous()
    await playing('r-t1')
    await expect.poll(() => api().active?.position).toBe(1)
  })

  it('moves forward on a natural end after a step back', async () => {
    mount()
    await api().start('l1', { shuffle: false })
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
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    api().next()
    await playing('r-t2')
    api().previous()
    await playing('r-t1')
    await deleteTune(db, 't2', { deleteRecordings: false })
    endTune()
    await playing('r-t3')
    await expect.poll(() => api().active?.position).toBe(3)
  })

  it('ends quietly when its list is deleted while it plays', async () => {
    mount()
    await api().start('l1', { shuffle: false })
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
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    player().play({ kind: 'recording', id: 'r-t3' }, { origin: { context: 'row' } })
    await expect.poll(() => api().active).toBeNull()
    await playing('r-t3')
  })

  it('detaches when another surface plays the same recording', async () => {
    mount()
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    player().play({ kind: 'recording', id: 'r-t1' }, { origin: { context: 'row' } })
    await expect.poll(() => api().active).toBeNull()
  })

  it('detaches when the player closes', async () => {
    mount()
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    player().close()
    await expect.poll(() => api().active).toBeNull()
  })

  it('stops with a message when every remaining tune fails', async () => {
    mount()
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    const refuse = vi.spyOn(element, 'play').mockRejectedValue(new Error('refused'))
    endTune()
    await expect.poll(() => api().active?.message).toBe(NOTHING_LEFT)
    await expect.poll(() => player().item).toBeNull()
    // Both later tunes were tried before the list gave up.
    expect(refuse.mock.calls.length).toBeGreaterThanOrEqual(2)
    expect(api().active).toMatchObject({ listId: 'l1', count: 3 })
    api().end()
    await expect.poll(() => api().active).toBeNull()
  })

  it('keeps shuffle and repeat through a remount', async () => {
    const first = mount()
    await api().start('l1', { shuffle: true })
    await expect.poll(() => api().active?.shuffled).toBe(true)
    api().cycleRepeat()
    await expect.poll(() => api().active?.repeat).toBe('list')
    expect(localStorage.getItem(SHUFFLE_KEY)).toBe('true')
    expect(localStorage.getItem(REPEAT_KEY)).toBe('list')
    first.unmount()

    mount()
    await api().start('l1')
    await expect.poll(() => api().active).toMatchObject({ shuffled: true, repeat: 'list' })
  })

  it('writes shuffle off when the list plays in order', async () => {
    mount()
    await api().start('l1', { shuffle: true })
    await expect.poll(() => api().active?.shuffled).toBe(true)
    await api().start('l1', { shuffle: false })
    await expect.poll(() => api().active?.shuffled).toBe(false)
    expect(localStorage.getItem(SHUFFLE_KEY)).toBe('false')
    api().toggleShuffle()
    await expect.poll(() => api().active?.shuffled).toBe(true)
    expect(localStorage.getItem(SHUFFLE_KEY)).toBe('true')
  })

  it('gives way to a play elsewhere while it reads the list', async () => {
    mount()
    const open = holdReads()
    const started = api().start('l1', { shuffle: false })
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
    await api().start('l1', { shuffle: false })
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
    await api().start('l1', { shuffle: false })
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
    await api().start('l1', { shuffle: false })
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
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    const open = holdReads()
    expect(api().jump('t3')).toBe(true)
    endTune()
    open()
    await playing('r-t3')
    await expect.poll(() => api().active?.position).toBe(3)
    expect(calls).not.toContain('play r-t2')
  })

  it('does not hold a refusal from the tune before against the new one', async () => {
    mount()
    await api().start('l1', { shuffle: false })
    let refuse: (reason: Error) => void = () => {}
    const late = new Promise<void>((_, reject) => (refuse = reject))
    late.catch(() => {})
    // The next play starts, then is refused only after the tune after it has loaded.
    vi.spyOn(element, 'play').mockImplementationOnce(() => {
      element.paused = false
      element.dispatchEvent(new Event('play'))
      return late
    })
    api().jump('t1')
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
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    endTune()
    await playing('r-t3')
    expect(calls).toContain('play r-t2')
    expect(api().active).toMatchObject({ position: 3, message: null })
  })

  it('stops with a message when every remaining tune cannot be fetched', async () => {
    await db.recording_files.bulkDelete(['r-t2', 'r-t3'])
    mount({ download: async () => null })
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    endTune()
    await expect.poll(() => api().active?.message).toBe(NOTHING_LEFT)
    await expect.poll(() => player().item).toBeNull()
  })

  it('ends as usual when only passed-over tunes are left', async () => {
    mount()
    await api().start('l1', { shuffle: false })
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
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    vi.spyOn(element, 'play').mockRejectedValue(new Error('refused'))
    endTune()
    await expect.poll(() => api().active?.message).toBe(NOTHING_LEFT)
    shownDb = openTestDb()
    rendered.rerender()
    await expect.poll(() => api().active).toBeNull()
  })

  it('plays nothing once unmounted mid-read', async () => {
    const rendered = mount()
    const open = holdReads()
    const started = api().start('l1', { shuffle: false })
    rendered.unmount()
    open()
    await started
    expect(calls).not.toContain('play r-t1')
  })

  it('drops a start whose read outlives a user switch', async () => {
    const rendered = mount()
    const open = holdReads()
    const started = api().start('l1', { shuffle: false })
    shownDb = openTestDb()
    rendered.rerender()
    open()
    await started
    expect(api().active).toBeNull()
    expect(calls).not.toContain('play r-t1')
  })

  it('drops a start whose read outlives an end', async () => {
    mount()
    const open = holdReads()
    const started = api().start('l1', { shuffle: false })
    api().end()
    open()
    await started
    expect(api().active).toBeNull()
    expect(calls).not.toContain('play r-t1')
  })

  it('keeps a shuffle turned off when a step back finds nothing', async () => {
    mount()
    await api().start('l1', { shuffle: true })
    await expect.poll(() => api().active?.shuffled).toBe(true)
    expect(api().jump('t3')).toBe(true)
    await playing('r-t3')
    api().toggleShuffle()
    await expect.poll(() => api().active).toMatchObject({ shuffled: false, position: 3 })
    await deleteTune(db, 't1', { deleteRecordings: false })
    await deleteTune(db, 't2', { deleteRecordings: false })
    const seek = vi.spyOn(engine, 'seek')
    api().previous()
    await expect.poll(() => seek.mock.calls.length).toBe(1)
    expect(api().active).toMatchObject({ shuffled: false, position: 3 })
    expect(loadedId()).toBe('r-t3')
  })

  it('stops for a next past the end while a turn to the last tune is pending', async () => {
    mount()
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    const open = holdReads()
    expect(api().jump('t3')).toBe(true)
    api().next()
    await expect.poll(() => api().active).toBeNull()
    expect(engine.getState().playing).toBe(false)
    open()
    await Promise.all(reads)
    expect(calls).not.toContain('play r-t3')
    expect(loadedId()).toBe('r-t1')
  })

  it('playlist auto-advance reports queue playlist and trigger auto_advance with source list, a jump as a tap', async () => {
    mount()
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    t += 3_000
    endTune()
    await playing('r-t2')
    t += 2_000
    api().next()
    await playing('r-t3')
    t += 1_000
    expect(api().jump('t1')).toBe(true)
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
        played('r-t1', 'chosen', 'closed'),
      ])
  })

  it('a replay under repeat one reports as an auto advance', async () => {
    mount()
    await api().start('l1', { shuffle: false })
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

  it('a one-tune list replaying under repeat list reports as a playlist auto advance', async () => {
    await db.list_items.bulkDelete(['i-t2', 'i-t3'])
    mount()
    await api().start('l1', { shuffle: false })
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
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    await db.recordings.bulkPut(oldestRecordings())
    await expect.poll(() => hook.current.playing.plays('r-t1')).toBe(false)
    const replay = vi.spyOn(element, 'play')
    endTune()
    await expect.poll(() => replay.mock.calls.length).toBe(1)
    expect(loadedId()).toBe('r-t1')
    expect(api().active?.message).toBeNull()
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
    await api().start('l1', { shuffle: false })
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
    await api().start('l1', { shuffle: true })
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
    await api().start('l1', { shuffle: false })
    await playing('r-t1')
    expect(api().jump('t3')).toBe(true)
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
})
