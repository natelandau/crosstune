import { page } from 'vitest/browser'
import { expect, it, vi } from 'vitest'
import { renderWithProviders } from '../../test/render'
import { fakePlaybackEngine, fakePlayer } from '../../test/providers'
import { RowList } from '../../ui/RowList'
import { PlaybackEngineContext } from '../player/PlaybackEngineProvider'
import { PlayerContext } from '../player/usePlayer'
import {
  PlaybackQueueContext,
  type PlaybackQueue,
  type ActiveQueue,
} from '../player/usePlaybackQueue'
import { playListName } from './listPlayCopy'
import { ListRow } from './ListRow'
import type { ListSummary } from './useLists'

const AT = '2026-01-01T00:00:00.000Z'
const LIST: ListSummary = {
  id: 'l1',
  name: 'Thursday jam',
  position: 0,
  created_at: AT,
  updated_at: AT,
  deleted_at: null,
  server_seq: 0,
  count: 3,
  lastEditedAt: AT,
}

function playback(active: Partial<ActiveQueue>): PlaybackQueue {
  return {
    active: {
      source: { kind: 'list', listId: 'l1' },
      name: 'Thursday jam',
      key: 't1',
      position: 2,
      count: 3,
      upcoming: ['t3'],
      passedOver: new Set(),
      titles: null,
      listItems: new Map(),
      shuffled: false,
      repeat: 'off',
      canGoNext: true,
      canGoPrevious: true,
      settled: true,
      ...active,
    },
    endMessage: null,
    startList: vi.fn(),
    startTune: vi.fn(),
    jump: vi.fn(),
    next: vi.fn(),
    previous: vi.fn(),
    toggleShuffle: vi.fn(),
    cycleRepeat: vi.fn(),
    end: vi.fn(),
  }
}

function idle(): PlaybackQueue {
  return { ...playback({}), active: null }
}

function mount(value: PlaybackQueue, density: 'pointer' | 'touch' = 'touch') {
  const engine = fakePlaybackEngine()
  const play = vi.spyOn(engine, 'play')
  const onPlay = vi.fn()
  renderWithProviders(
    <PlaybackEngineContext.Provider value={engine}>
      <PlayerContext.Provider value={fakePlayer({ item: { kind: 'recording', id: 'r1' } })}>
        <PlaybackQueueContext.Provider value={value}>
          <RowList label="Lists">
            <ListRow list={LIST} playable onPlay={onPlay} onRename={vi.fn()} onDelete={vi.fn()} />
          </RowList>
        </PlaybackQueueContext.Provider>
      </PlayerContext.Provider>
    </PlaybackEngineContext.Provider>,
    { density },
  )
  return { play, onPlay }
}

it.each(['pointer', 'touch'] as const)(
  'offers no play button on a list that is not playing, on %s',
  async (density) => {
    mount(idle(), density)
    await expect.element(page.getByRole('row', { name: /Thursday jam/ })).toBeVisible()
    await expect
      .element(page.getByRole('button', { name: playListName(LIST.name) }))
      .not.toBeInTheDocument()
  },
)

it('resumes, not restarts, the paused playing list', async () => {
  const { play, onPlay } = mount(playback({ settled: true }))
  const control = page.getByRole('button', { name: playListName(LIST.name) })
  await expect.element(control).toBeEnabled()
  await control.click()
  await expect.poll(() => play.mock.calls.length).toBe(1)
  expect(onPlay).not.toHaveBeenCalled()
})

it('holds the playing list control while the next tune loads', async () => {
  mount(playback({ settled: false }))
  await expect.element(page.getByRole('button', { name: playListName(LIST.name) })).toBeDisabled()
})

it('lets the playing list control act once its tune has loaded', async () => {
  mount(playback({ settled: true }))
  await expect.element(page.getByRole('button', { name: playListName(LIST.name) })).toBeEnabled()
})
