import { expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { ListToggle, QueueControls } from '../../features/player/QueueControls'
import { PlaybackQueueContext, type PlaybackQueue } from '../../features/player/usePlaybackQueue'
import { PlayerContext, type Player } from '../../features/player/usePlayer'
import { NEXT_TUNE, PREVIOUS_TUNE } from '../../features/player/playerCopy'
import { SKIP_BACK, SKIP_FORWARD } from './Transport'
import { TransportRow } from '../../features/practice/TransportRow'
import { SHUFFLE } from '../../features/lists/listPlayCopy'
import { PAUSE } from '../../features/player/transportCopy'
import { renderWithProviders } from '../../test/render'
import { NextTuneGlyph, PreviousTuneGlyph } from './glyphs'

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

it('every transport button keeps its name with the new glyphs', async () => {
  renderWithProviders(
    <PlayerContext value={player}>
      <PlaybackQueueContext value={playback}>
        <TransportRow
          playing
          repeatName={null}
          disabled={false}
          onTogglePlay={() => {}}
          onSkip={() => {}}
        />
        <QueueControls hasRoomForListToggles />
      </PlaybackQueueContext>
    </PlayerContext>,
  )

  const glyphOf = (name: string | RegExp) =>
    page.getByRole('button', { name }).element().querySelector('svg')?.dataset.glyph
  expect(glyphOf(SKIP_BACK)).toBe('skip-back-15')
  expect(glyphOf(SKIP_FORWARD)).toBe('skip-forward-15')
  expect(glyphOf(PREVIOUS_TUNE)).toBe('previous-tune')
  expect(glyphOf(NEXT_TUNE)).toBe('next-tune')
  await expect.element(page.getByRole('button', { name: PAUSE })).toBeInTheDocument()
})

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

/**
 * Which way a glyph's shapes point on screen: a shape points left when its leftmost point sits at
 * the glyph's middle height, as a tip does, rather than at a top or bottom corner.
 */
function pointsLeft(svg: SVGSVGElement): boolean {
  const box = svg.getBoundingClientRect()
  let leftmost = { x: Infinity, y: 0 }
  for (const path of svg.querySelectorAll('path')) {
    const matrix = path.getScreenCTM()!
    const length = path.getTotalLength()
    for (let at = 0; at <= length; at += length / 400) {
      const point = path.getPointAtLength(at).matrixTransform(matrix)
      if (point.x < leftmost.x) leftmost = { x: point.x, y: point.y }
    }
  }
  return Math.abs(leftmost.y - (box.top + box.height / 2)) < box.height / 8
}

it.each([
  { name: 'previous tune', Glyph: PreviousTuneGlyph, left: true },
  { name: 'next tune', Glyph: NextTuneGlyph, left: false },
])('the $name glyph points left=$left', ({ Glyph, left }) => {
  renderWithProviders(<Glyph className="size-12" />)
  expect(pointsLeft(document.querySelector('svg')!)).toBe(left)
})
