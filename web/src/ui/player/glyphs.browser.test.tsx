import { expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { ListToggle } from '../../features/player/QueueControls'
import { PlaybackQueueContext, type PlaybackQueue } from '../../features/player/usePlaybackQueue'
import { PlayerContext, type Player } from '../../features/player/usePlayer'
import { SHUFFLE } from '../../features/lists/listPlayCopy'
import { renderWithProviders } from '../../test/render'

const player: Player = {
  item: { kind: 'recording', id: 'r1' },
  start: { at: 0, loop: null },
  appliesSavedSettings: false,
  play: vi.fn(),
  close: vi.fn(),
  linkStopped: false,
  stopLink: vi.fn(),
  restartLink: vi.fn(),
  returnFocus: vi.fn(),
}

const playback: PlaybackQueue = {
  active: {
    source: { kind: 'list', listId: 'l1' },
    name: 'List',
    key: 't1',
    position: 0,
    count: 3,
    upcoming: ['t2', 't3'],
    passedOver: new Set(),
    titles: null,
    listItems: new Map(),
    shuffled: true,
    repeat: 'list',
    canGoNext: true,
    canGoPrevious: true,
    settled: true,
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

it.each([
  { on: true, pressed: 'true' },
  { on: false, pressed: 'false' },
])('a list toggle that is on=$on shows its dot only when on', async ({ on, pressed }) => {
  const active = {
    ...playback.active!,
    shuffled: on,
    repeat: on ? ('list' as const) : ('off' as const),
  }
  renderWithProviders(
    <PlayerContext value={player}>
      <PlaybackQueueContext value={{ ...playback, active }}>
        <ListToggle kind="shuffle" />
        <ListToggle kind="repeat" />
      </PlaybackQueueContext>
    </PlayerContext>,
  )
  for (const name of [SHUFFLE, /^Repeat/]) {
    const toggle = page.getByRole('button', { name })
    await expect.element(toggle).toHaveAttribute('aria-pressed', pressed)
    expect(toggle.element().querySelector('[data-on-dot]') !== null).toBe(on)
  }
})
