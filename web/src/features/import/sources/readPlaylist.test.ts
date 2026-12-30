import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { playlistPart, playlistTrack } from '../../../test/playlist'
import type { PlaylistOutcome, SyncEngine } from '../../../sync/types'
import { IMPORT_LIMIT } from '../review/reviewModel'
import { readPlaylist, type PlaylistRead } from './readPlaylist'

const URL = 'https://tidal.com/playlist/0f3a4f0e-6a52-4a34-9a59-2b3b0d0d9f11'
const wait = (waitSeconds: number | null): PlaylistOutcome => ({ kind: 'wait', waitSeconds })

beforeEach(() => vi.useFakeTimers())
afterEach(() => vi.useRealTimers())

/** Reads with these answers in turn, the last one again and again. */
async function read(answers: PlaylistOutcome[], from?: PlaylistRead) {
  const send = vi.fn<SyncEngine['readPlaylist']>(
    async () => (answers.length > 1 ? answers.shift() : answers[0])!,
  )
  const { signal } = new AbortController()
  const reading = readPlaylist(URL, { send, signal, from })
  await vi.runAllTimersAsync()
  const result = await reading
  return {
    result,
    titles: result.tunes.map(({ title }) => title),
    positions: send.mock.calls.map(([, position]) => position),
  }
}

describe('readPlaylist', () => {
  it('waits and goes on', async () => {
    const { result, titles, positions } = await read([
      playlistPart(['Lost Girl'], 'p2', 'Jam'),
      wait(3),
      wait(null),
      playlistPart(['Sally Ann'], 'p3'),
      wait(1),
      playlistPart(['Cluck Old Hen'], null),
    ])
    expect(titles).toEqual(['Lost Girl', 'Sally Ann', 'Cluck Old Hen'])
    expect(result).toMatchObject({ name: 'Jam', stop: null })
    expect(positions).toEqual([null, 'p2', 'p2', 'p2', 'p3', 'p3'])
  })

  it('names the tune without what the service added, and keeps the rest', async () => {
    const { result } = await read([playlistPart(['Lost Girl (Live)'], null)])
    const { performer, url } = playlistTrack('Lost Girl (Live)')
    expect(result.tunes).toEqual([
      expect.objectContaining({
        title: 'Lost Girl',
        performer,
        learnedFromNames: [],
        links: [{ url, title: 'Lost Girl (Live)' }],
      }),
    ])
  })

  it.each<[string, PlaylistOutcome[], PlaylistRead['stop'], number]>([
    ['a service that stays busy', [wait(1)], 'failed', 4],
    ['a wait of hours', [wait(7200)], 'failed', 1],
    ['a read that fails', [{ kind: 'failed' }], 'failed', 1],
    ['a playlist that nobody can open', [{ kind: 'not_found' }], 'not_found', 1],
    ['a lost connection', [{ kind: 'offline' }], 'offline', 1],
    ['reading that is off', [{ kind: 'unavailable' }], 'unavailable', 1],
    ['three parts in a row with no tracks', [playlistPart([], 'more')], 'failed', 3],
  ])('stops at %s, and keeps the tunes and the place', async (_, answers, stop, sends) => {
    const { result, titles, positions } = await read([
      playlistPart(['Lost Girl'], 'p2', 'Jam'),
      ...answers,
    ])
    expect(titles).toEqual(['Lost Girl'])
    expect(result).toMatchObject({ name: 'Jam', stop })
    expect(result.position).toBe(answers[0]?.kind === 'ok' ? 'more' : 'p2')
    expect(positions).toHaveLength(1 + sends)
  })

  it('goes on from the place where a read stopped', async () => {
    const { result: stopped } = await read([
      playlistPart(['Lost Girl'], 'p2', 'Jam'),
      { kind: 'failed', cause: 'timed_out' },
    ])
    expect(stopped.cause).toBe('timed_out')
    const { result, titles, positions } = await read([playlistPart(['Sally Ann'], null)], stopped)
    expect(positions).toEqual(['p2'])
    expect(titles).toEqual(['Lost Girl', 'Sally Ann'])
    expect(result).toMatchObject({ name: 'Jam', stop: null })
  })

  it('reads no more than one import can hold', async () => {
    const half = Array.from({ length: IMPORT_LIMIT / 2 }, (_, index) => `Tune ${index}`)
    const { result, positions } = await read([playlistPart(half, 'more')])
    expect(positions).toHaveLength(2)
    expect(result).toMatchObject({ stop: null, position: 'more' })
  })

  it('sends nothing more once it is left', async () => {
    const stop = new AbortController()
    const send = vi.fn<SyncEngine['readPlaylist']>(async () => wait(3))
    const reading = readPlaylist(URL, { send, signal: stop.signal })
    await vi.advanceTimersByTimeAsync(1000)
    stop.abort()
    await vi.runAllTimersAsync()
    await reading
    expect(send).toHaveBeenCalledTimes(1)
  })
})
