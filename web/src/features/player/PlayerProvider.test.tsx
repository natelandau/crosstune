import { act, render, renderHook, screen } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { DbContext } from '../../db/DbProvider'
import type { CrosstuneDb } from '../../db/schema'
import { deleteRecording } from '../../commands/recordings'
import { openTestDb } from '../../test/db'
import { fakePlaybackEngine } from '../../test/providers'
import { entitlementRow, oldestRecordings, recordingRow } from '../../test/rows'
import { PlayingRecordingsProvider } from '../../billing/PlayingRecordingsProvider'
import {
  usePlayingRecordings,
  usePlayingRecordingsSettled,
} from '../../billing/usePlayingRecordings'
import { usePagePlayback, useShowsRecordingPage } from './pagePlayback'
import { PlaybackEngineContext, PlaybackEngineProvider } from './PlaybackEngineProvider'
import type { PlaybackEngine } from './playbackEngine'
import { PlayerProvider } from './PlayerProvider'
import { usePlayer, type Player } from './usePlayer'

const LOOP = { id: 'loop-1', label: 'A part', fromS: 5, toS: 8 }

afterEach(() => {
  vi.useRealTimers()
})

/** Fails every read of the recordings below Dexie's queries, however one is written. */
function failRecordingReads(db: CrosstuneDb) {
  const fail = () => Promise.reject(new Error('read failed'))
  // Middleware joins a database as it opens.
  db.close({ disableAutoOpen: false })
  db.use({
    stack: 'dbcore',
    name: 'failRecordingReads',
    create: (core) => ({
      ...core,
      table: (name) => {
        const table = core.table(name)
        if (name !== 'recordings') return table
        return { ...table, get: fail, getMany: fail, query: fail, openCursor: fail, count: fail }
      },
    }),
  })
}

function renderPlayer(playbackEngine?: PlaybackEngine, db: CrosstuneDb = openTestDb()) {
  const seen: { current: Player | null } = { current: null }
  function Consumer() {
    const player = usePlayer()
    const { limit, counted } = usePlayingRecordings()
    const settled = usePlayingRecordingsSettled()
    seen.current = player
    return (
      <>
        <p>{player.item?.id ?? 'none'}</p>
        <p>
          {counted} counted, limit {limit ?? 'none'}
        </p>
        <p>{settled ? 'settled' : 'reading'}</p>
      </>
    )
  }
  const tree = (
    <PlayerProvider>
      <Consumer />
    </PlayerProvider>
  )
  render(
    <DbContext.Provider value={db}>
      <PlayingRecordingsProvider>
        {playbackEngine ? (
          <PlaybackEngineContext.Provider value={playbackEngine}>
            {tree}
          </PlaybackEngineContext.Provider>
        ) : (
          <PlaybackEngineProvider>{tree}</PlaybackEngineProvider>
        )}
      </PlayingRecordingsProvider>
    </DbContext.Provider>,
  )
  const player = () => {
    if (!seen.current) throw new Error('consumer did not render')
    return seen.current
  }
  return { player }
}

describe('PlayerProvider', () => {
  it('starts with nothing loaded', () => {
    renderPlayer()
    expect(screen.getByText('none')).toBeInTheDocument()
  })

  it('plays a link', () => {
    const { player } = renderPlayer()
    act(() => player().play({ kind: 'link', id: 'l1' }))
    expect(screen.getByText('l1')).toBeInTheDocument()
  })

  it('lets play replace a loaded link', () => {
    const { player } = renderPlayer()
    act(() => player().play({ kind: 'link', id: 'l1' }))
    act(() => player().play({ kind: 'link', id: 'l2' }))
    expect(screen.getByText('l2')).toBeInTheDocument()
  })

  it('holds where play asked the item to start, or its start when none is asked', () => {
    const { player } = renderPlayer()
    act(() => player().play({ kind: 'link', id: 'l1' }, { at: 30_000, loop: LOOP }))
    expect(player().start).toEqual({ at: 30_000, loop: LOOP })
    act(() => player().play({ kind: 'link', id: 'l2' }))
    expect(player().start).toEqual({ at: 0, loop: null })
  })

  it('clears the loaded link on close', () => {
    const { player } = renderPlayer()
    act(() => player().play({ kind: 'link', id: 'l1' }))
    act(() => player().close())
    expect(screen.getByText('none')).toBeInTheDocument()
  })

  it('stops a loaded link, plays it again, and stops it again', () => {
    const { player } = renderPlayer()
    act(() => player().play({ kind: 'link', id: 'l1' }))
    act(() => player().stopLink())
    expect(player().linkStopped).toBe(true)
    act(() => player().restartLink())
    expect(player().linkStopped).toBe(false)
    act(() => player().stopLink())
    expect(player().linkStopped).toBe(true)
  })

  it.each([
    ['another link', { kind: 'link', id: 'l2' }],
    ['the same link again', { kind: 'link', id: 'l1' }],
    ['a recording', { kind: 'recording', id: 'r1' }],
  ] as const)('a stopped link plays again when play loads %s', (_name, next) => {
    const { player } = renderPlayer()
    act(() => player().play({ kind: 'link', id: 'l1' }))
    act(() => player().stopLink())
    act(() => player().play(next))
    expect(player().linkStopped).toBe(false)
  })

  it('keeps play, close, and returnFocus stable across state changes', () => {
    const { player } = renderPlayer()
    const before = player()
    act(() => before.play({ kind: 'link', id: 'l1' }))
    const after = player()
    expect(after.play).toBe(before.play)
    expect(after.close).toBe(before.close)
    expect(after.returnFocus).toBe(before.returnFocus)
  })

  it('throws when usePlayer is used outside the provider', () => {
    expect(() => renderHook(() => usePlayer())).toThrow(
      'usePlayer must be used inside PlayerProvider',
    )
  })

  it('primes the playback engine synchronously when playing a recording', () => {
    const engine = fakePlaybackEngine()
    const prime = vi.spyOn(engine, 'prime')
    const { player } = renderPlayer(engine)
    act(() => player().play({ kind: 'recording', id: 'r1' }))
    expect(prime).toHaveBeenCalledTimes(1)
  })

  it('never primes the engine for a link, which has no AudioContext to grab early', () => {
    const engine = fakePlaybackEngine()
    const prime = vi.spyOn(engine, 'prime')
    const { player } = renderPlayer(engine)
    act(() => player().play({ kind: 'link', id: 'l1' }))
    expect(prime).not.toHaveBeenCalled()
  })

  describe('with seven recordings', () => {
    const premium = {
      premium_source: 'stripe',
      premium_expires_at: '2026-10-10T12:00:10.000Z',
    }

    async function sevenRecordings() {
      const db = openTestDb()
      await db.recordings.bulkPut(oldestRecordings(7))
      return db
    }

    it('plays the fifth oldest on a free plan, refuses the sixth, and still plays a link', async () => {
      const db = await sevenRecordings()
      await db.entitlements.put(entitlementRow())
      const engine = fakePlaybackEngine()
      const prime = vi.spyOn(engine, 'prime')
      const { player } = renderPlayer(engine, db)
      await screen.findByText('7 counted, limit 5')
      act(() => player().play({ kind: 'recording', id: 'oldest-6' }))
      expect(screen.getByText('none')).toBeInTheDocument()
      expect(prime).not.toHaveBeenCalled()
      act(() => player().play({ kind: 'recording', id: 'oldest-5' }))
      expect(screen.getByText('oldest-5')).toBeInTheDocument()
      act(() => player().play({ kind: 'link', id: 'l1' }))
      expect(screen.getByText('l1')).toBeInTheDocument()
    })

    it('plays every recording while the plan is unknown, and keeps it as the rows are read', async () => {
      const { player } = renderPlayer(fakePlaybackEngine(), await sevenRecordings())
      act(() => player().play({ kind: 'recording', id: 'oldest-7' }))
      await screen.findByText('7 counted, limit none')
      expect(screen.getByText('oldest-7')).toBeInTheDocument()
    })

    it('plays every recording when they cannot be read, throwing nothing', async () => {
      const db = await sevenRecordings()
      await db.entitlements.put(entitlementRow())
      failRecordingReads(db)
      const { player } = renderPlayer(fakePlaybackEngine(), db)
      await screen.findByText('settled')
      // The plan is free, so only a failed read leaves no limit.
      expect(screen.getByText('0 counted, limit none')).toBeInTheDocument()
      act(() => player().play({ kind: 'recording', id: 'oldest-7' }))
      expect(screen.getByText('oldest-7')).toBeInTheDocument()
    })

    it.each([
      [
        'another is deleted',
        (db: CrosstuneDb) => deleteRecording(db, 'oldest-1'),
        '6 counted, limit 5',
      ],
      [
        'a sync brings an older one that takes its place',
        (db: CrosstuneDb) =>
          db.recordings.put(
            recordingRow('older', { created_at: '2024-01-01T00:00:00.000Z', server_seq: 8 }),
          ),
        '8 counted, limit 5',
      ],
    ])('keeps the loaded recording when %s', async (_, change, after) => {
      const db = await sevenRecordings()
      await db.entitlements.put(entitlementRow())
      const { player } = renderPlayer(fakePlaybackEngine(), db)
      await screen.findByText('7 counted, limit 5')
      act(() => player().play({ kind: 'recording', id: 'oldest-5' }))
      await act(async () => {
        await change(db)
      })
      await screen.findByText(after)
      expect(screen.getByText('oldest-5')).toBeInTheDocument()
    })

    it.each([
      ['unloads the sixth', 'oldest-6', 'none'],
      ['keeps the fifth', 'oldest-5', 'oldest-5'],
    ])('%s once Premium ends, with no sync', async (_, id, left) => {
      const db = await sevenRecordings()
      await db.entitlements.put(entitlementRow(premium))
      vi.useFakeTimers({ toFake: ['Date', 'setTimeout', 'clearTimeout'] })
      vi.setSystemTime(new Date('2026-10-10T12:00:00.000Z'))
      const { player } = renderPlayer(fakePlaybackEngine(), db)
      await vi.waitFor(() => expect(screen.getByText('7 counted, limit none')).toBeInTheDocument())
      act(() => player().play({ kind: 'recording', id }))
      expect(screen.getByText(id)).toBeInTheDocument()

      await act(() => vi.advanceTimersByTimeAsync(10_000))
      await vi.waitFor(() => expect(screen.getByText('7 counted, limit 5')).toBeInTheDocument())
      expect(screen.getByText(left)).toBeInTheDocument()
    })
  })

  describe("a recording's page", () => {
    function Page({ id }: { id: string }) {
      useShowsRecordingPage(id)
      return null
    }

    /** The player under the pages named by `pages`, each keyed so a new key is a new page. */
    function renderWithPages(initial: readonly (readonly [key: string, id: string])[]) {
      const seen: { player: Player | null; onPage: boolean } = { player: null, onPage: false }
      function Consumer() {
        seen.player = usePlayer()
        seen.onPage = usePagePlayback().onPage
        return null
      }
      const db = openTestDb()
      const engine = fakePlaybackEngine()
      const tree = (pages: readonly (readonly [string, string])[]) => (
        <DbContext.Provider value={db}>
          <PlaybackEngineContext.Provider value={engine}>
            <PlayerProvider>
              {pages.map(([key, id]) => (
                <Page key={key} id={id} />
              ))}
              <Consumer />
            </PlayerProvider>
          </PlaybackEngineContext.Provider>
        </DbContext.Provider>
      )
      const { rerender } = render(tree(initial))
      return {
        player: () => seen.player!,
        onPage: () => seen.onPage,
        show: (pages: readonly (readonly [string, string])[]) => rerender(tree(pages)),
      }
    }

    it('stops playback its page started once the page goes', () => {
      const { player, onPage, show } = renderWithPages([['a', 'r1']])
      act(() => player().play({ kind: 'recording', id: 'r1' }, { fromPage: true }))
      expect(player().item).toEqual({ kind: 'recording', id: 'r1' })
      expect(onPage()).toBe(true)
      show([])
      expect(player().item).toBeNull()
      expect(onPage()).toBe(false)
    })

    it('keeps playback started elsewhere once the page goes', () => {
      const { player, onPage, show } = renderWithPages([['a', 'r1']])
      act(() => player().play({ kind: 'recording', id: 'r1' }))
      expect(onPage()).toBe(true)
      show([])
      expect(player().item).toEqual({ kind: 'recording', id: 'r1' })
      expect(onPage()).toBe(false)
    })

    it('hands playback to a load from elsewhere, even of the same recording', () => {
      const { player, show } = renderWithPages([['a', 'r1']])
      act(() => player().play({ kind: 'recording', id: 'r1' }, { fromPage: true }))
      act(() => player().play({ kind: 'recording', id: 'r1' }))
      show([])
      expect(player().item).toEqual({ kind: 'recording', id: 'r1' })
    })

    it("keeps the page's playback while a page of the recording takes its place", () => {
      const { player, onPage, show } = renderWithPages([['a', 'r1']])
      act(() => player().play({ kind: 'recording', id: 'r1' }, { fromPage: true }))
      show([['b', 'r1']])
      expect(player().item).toEqual({ kind: 'recording', id: 'r1' })
      expect(onPage()).toBe(true)
    })

    it('is not the player while it shows a recording other than the loaded one', () => {
      const { player, onPage } = renderWithPages([['a', 'r2']])
      act(() => player().play({ kind: 'recording', id: 'r1' }))
      expect(onPage()).toBe(false)
    })
  })
})
