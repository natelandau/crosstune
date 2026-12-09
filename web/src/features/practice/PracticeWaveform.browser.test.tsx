import { act, render } from '@testing-library/react'
import { MotionConfig } from 'motion/react'
import { useState, type RefObject } from 'react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { fakePlaybackEngine, FakeAudioElement, playbackSettings } from '../../test/providers'
import type { EngineClock, PlaybackEngine } from '../player/playbackEngine'
import { PlaybackEngineContext } from '../player/PlaybackEngineProvider'
import { usePlayheadClock } from '../player/playheadClock'
import { LOOP_END, LOOP_START } from './LoopHandle'
import { loopAt } from '../../domain/loopModel'
import { WAVEFORM_LABEL, LOOP_NAME } from './practiceCopy'
import { MOMENTUM_TAU_MS } from './practiceZoom'
import { PracticeWaveform, type WaveformLoop } from './PracticeWaveform'
import { tap } from '../../platform/haptics'
import { stampAxes } from '../../test/render'

vi.mock('../../platform/haptics', () => ({ tap: vi.fn() }))

const LENGTH_MS = 60_000
const WIDTH_PX = 400
const PX_PER_S = 100

/** A clock that never ticks, so the playhead only moves when a test moves it. */
const stillClock: EngineClock = { every: () => () => {}, after: () => () => {} }

afterEach(() => {
  vi.useRealTimers()
  vi.mocked(tap).mockClear()
})

function Harness({
  engine,
  loops,
  initialSelected,
  spies,
  pinches,
}: {
  engine: PlaybackEngine
  loops: WaveformLoop[]
  initialSelected: string | null
  spies: Spies
  pinches: RefObject<number>
}) {
  const playhead = usePlayheadClock(engine)
  const [selectedId, setSelectedId] = useState(initialSelected)
  const [renamingId, setRenamingId] = useState<string | null>(null)
  const selectedLoop = loops.find((loop) => loop.id === selectedId) ?? null
  return (
    <div style={{ width: WIDTH_PX }}>
      <PracticeWaveform
        shown={null}
        loops={loops}
        selected={
          selectedLoop
            ? {
                id: selectedLoop.id,
                name: selectedLoop.name,
                color: selectedLoop.color,
                span: { startMs: selectedLoop.startMs, endMs: selectedLoop.endMs },
              }
            : null
        }
        pxPerS={PX_PER_S}
        widthPx={WIDTH_PX}
        bounds={{ startMs: 0, endMs: LENGTH_MS }}
        playhead={playhead}
        renamingId={renamingId}
        onTap={(ms) => {
          spies.onTap(ms)
          setSelectedId(loopAt(ms, loops)?.id ?? null)
        }}
        onRenameStart={(id) => {
          spies.onRenameStart(id)
          setRenamingId(id)
        }}
        onRenameCommit={(id, label) => {
          spies.onRenameCommit(id, label)
          setRenamingId(null)
        }}
        onRenameCancel={() => {
          spies.onRenameCancel()
          setRenamingId(null)
        }}
        onDraft={spies.onDraft}
        onCommit={spies.onCommit}
        pinches={pinches}
      />
    </div>
  )
}

type Spies = ReturnType<typeof makeSpies>
const makeSpies = () => ({
  onTap: vi.fn(),
  onRenameStart: vi.fn(),
  onRenameCommit: vi.fn(),
  onRenameCancel: vi.fn(),
  onDraft: vi.fn(),
  onCommit: vi.fn(),
})

/** The waveform with the playhead at `positionMs` on a one-minute, untrimmed recording. */
function setup({
  positionMs = 20_000,
  playing = false,
  loops = [],
  selected = null,
  reduceMotion = false,
}: {
  positionMs?: number
  playing?: boolean
  loops?: WaveformLoop[]
  selected?: string | null
  reduceMotion?: boolean
} = {}) {
  const engine = fakePlaybackEngine(
    new FakeAudioElement() as unknown as HTMLAudioElement,
    stillClock,
  )
  engine.load(
    'blob:test',
    { fromS: 0, toS: LENGTH_MS / 1000, lengthMs: LENGTH_MS },
    playbackSettings,
    { title: 'Test recording' },
  )
  engine.seek(positionMs)
  if (playing) engine.play()
  const seek = vi.spyOn(engine, 'seek')
  const play = vi.spyOn(engine, 'play')
  const pause = vi.spyOn(engine, 'pause')
  const spies = makeSpies()
  const pinches = { current: 0 }
  render(
    <MotionConfig reducedMotion={reduceMotion ? 'always' : 'never'}>
      <PlaybackEngineContext.Provider value={engine}>
        <Harness
          engine={engine}
          loops={loops}
          initialSelected={selected}
          spies={spies}
          pinches={pinches}
        />
      </PlaybackEngineContext.Provider>
    </MotionConfig>,
  )
  return { engine, seek, play, pause, spies, pinches }
}

const waveform = () => document.querySelector<HTMLElement>('[data-practice-waveform]')!
const surface = () => page.getByRole('slider', { name: WAVEFORM_LABEL }).element()
const viewStart = () => Number(waveform().dataset.startMs)

/** The x within the waveform of a time, with the playhead at `centerMs`. */
const xAt = (ms: number, centerMs: number) => WIDTH_PX / 2 + ((ms - centerMs) / 1000) * PX_PER_S

function pointer(
  target: Element,
  type: string,
  x: number,
  {
    pointerType = 'mouse',
    id = 1,
    altKey = false,
  }: { pointerType?: string; id?: number; altKey?: boolean } = {},
) {
  const rect = waveform().getBoundingClientRect()
  target.dispatchEvent(
    new PointerEvent(type, {
      bubbles: true,
      cancelable: true,
      pointerId: id,
      isPrimary: true,
      button: 0,
      buttons: type === 'pointerup' ? 0 : 1,
      pointerType,
      altKey,
      clientX: rect.left + x,
      clientY: rect.top + 40,
    }),
  )
}

function drag(target: Element, from: number, to: number) {
  pointer(target, 'pointerdown', from)
  for (let i = 1; i <= 4; i++) pointer(target, 'pointermove', from + ((to - from) * i) / 4)
  pointer(target, 'pointerup', to)
}

const A: WaveformLoop = {
  id: 'a',
  startMs: 19_000,
  endMs: 20_500,
  color: 0,
  name: 'A part',
  label: 'A part',
}
const B: WaveformLoop = {
  id: 'b',
  startMs: 20_500,
  endMs: 23_000,
  color: 1,
  name: 'B part',
  label: 'B part',
}

describe('PracticeWaveform', () => {
  it('the playhead stays centered while the audio scrolls under it', async () => {
    const { seek } = setup()
    await expect.poll(viewStart).toBe(18_000)
    pointer(surface(), 'pointerdown', 200)
    pointer(surface(), 'pointermove', 250)
    pointer(surface(), 'pointermove', 300)
    await expect.poll(viewStart).toBe(17_000)
    expect(seek).not.toHaveBeenCalled()
    pointer(surface(), 'pointerup', 300)
    await expect.poll(() => seek.mock.calls).toEqual([[19_000]])
  })

  it('reads the position and moves it a second per arrow, five with Shift', async () => {
    const { seek } = setup()
    const slider = page.getByRole('slider', { name: WAVEFORM_LABEL })
    await expect.element(slider).toHaveAttribute('aria-valuetext', '0:20 of 1:00')
    ;(slider.element() as HTMLElement).focus()
    await userEvent.keyboard('{ArrowRight}')
    await expect.poll(() => seek.mock.lastCall).toEqual([21_000])
    await userEvent.keyboard('{Shift>}{ArrowLeft}{/Shift}')
    await expect.poll(() => seek.mock.lastCall).toEqual([16_000])
  })

  it('a scrub past 0:00 pulls on with resistance, draws the empty part blank, and springs back', async () => {
    const { seek } = setup({ positionMs: 2_000 })
    pointer(surface(), 'pointerdown', 100)
    pointer(surface(), 'pointermove', 250)
    pointer(surface(), 'pointermove', 390)
    await expect.poll(viewStart).toBeLessThan(-2_000)
    // The recording starts right of the playhead, so the bar is blank there and drawn past it.
    const painted = (x: number) => {
      const canvas = waveform().querySelector<HTMLCanvasElement>('[data-bars]')!
      const scale = window.devicePixelRatio || 1
      const y = Math.floor((canvas.clientHeight / 2) * scale)
      return canvas.getContext('2d')!.getImageData(Math.floor(x * scale), y, 1, 1).data[3]! > 0
    }
    await expect.poll(() => painted(WIDTH_PX - 10)).toBe(true)
    expect(painted(WIDTH_PX / 2 - 10)).toBe(false)
    const ticks = () => [...waveform().querySelectorAll<HTMLElement>('[data-tick]')]
    await expect.poll(() => ticks().length).toBeGreaterThan(0)
    const left = waveform().getBoundingClientRect().left
    await expect
      .poll(() => Math.min(...ticks().map((tick) => tick.getBoundingClientRect().left - left)))
      .toBeGreaterThanOrEqual(200)
    pointer(surface(), 'pointerup', 390)
    await expect.poll(() => seek.mock.calls).toEqual([[0]])
    await expect.poll(viewStart).toBe(-2_000)
  })

  it('a scrub past the end pulls on by less than the drag, then springs back and seeks the end', async () => {
    const { seek } = setup({ positionMs: 59_000 })
    // The playhead is drawn at the waveform's center, half its width after the view's start.
    const shown = () => viewStart() + ((WIDTH_PX / 2) * 1000) / PX_PER_S
    pointer(surface(), 'pointerdown', 300)
    pointer(surface(), 'pointermove', 200)
    // 290px left is 2.9s on, so 1.9s past the end without resistance.
    pointer(surface(), 'pointermove', 10)
    await expect.poll(shown).toBeGreaterThan(LENGTH_MS)
    expect(shown()).toBeLessThan(LENGTH_MS + 1_900)
    pointer(surface(), 'pointerup', 10)
    // The spring has not run a frame yet, so nothing is sought until it lands.
    expect(seek).not.toHaveBeenCalled()
    await expect.poll(() => seek.mock.calls).toEqual([[LENGTH_MS]])
    await expect.poll(shown).toBe(LENGTH_MS)
  })

  it('a scrub past an end settles there at once under reduced motion', async () => {
    const { seek } = setup({ positionMs: 59_000, reduceMotion: true })
    pointer(surface(), 'pointerdown', 300)
    pointer(surface(), 'pointermove', 200)
    pointer(surface(), 'pointermove', 10)
    await expect.poll(viewStart).toBeGreaterThan(LENGTH_MS - 2_000)
    pointer(surface(), 'pointerup', 10)
    expect(seek.mock.calls).toEqual([[LENGTH_MS]])
    await expect.poll(viewStart).toBe(LENGTH_MS - 2_000)
  })

  it('a press that catches the spring back drags on from where it is drawn', async () => {
    const { seek } = setup({ positionMs: 2_000 })
    pointer(surface(), 'pointerdown', 100)
    pointer(surface(), 'pointermove', 250)
    pointer(surface(), 'pointermove', 390)
    await expect.poll(viewStart).toBeLessThan(-2_000)
    const caught = viewStart()
    // Released and pressed again before the spring has run a frame.
    pointer(surface(), 'pointerup', 390)
    pointer(surface(), 'pointerdown', 390)
    pointer(surface(), 'pointermove', 400)
    await expect.poll(viewStart).not.toBe(caught)
    // 10px further on, under resistance, is well under 100ms; a press that re-stretched what
    // was already stretched would jump by several times that.
    expect(Math.abs(viewStart() - caught)).toBeLessThan(100)
    expect(seek).not.toHaveBeenCalled()
    pointer(surface(), 'pointerup', 400)
    await expect.poll(() => seek.mock.calls).toEqual([[0]])
  })

  it('a fling past the end scrolls on to the end and stops there', async () => {
    vi.useFakeTimers({ toFake: ['requestAnimationFrame', 'cancelAnimationFrame', 'performance'] })
    const { seek } = setup({ positionMs: 58_000 })
    const touch = { pointerType: 'touch' }
    pointer(surface(), 'pointerdown', 300, touch)
    vi.advanceTimersByTime(16)
    pointer(surface(), 'pointermove', 250, touch)
    vi.advanceTimersByTime(16)
    pointer(surface(), 'pointermove', 200, touch)
    pointer(surface(), 'pointerup', 200, touch)
    vi.advanceTimersByTime(MOMENTUM_TAU_MS)
    expect(seek).not.toHaveBeenCalled()
    vi.advanceTimersByTime(3 * MOMENTUM_TAU_MS)
    expect(seek.mock.calls).toEqual([[LENGTH_MS]])
  })

  it('a fling that ends at the end of the recording does not play on', async () => {
    vi.useFakeTimers({ toFake: ['requestAnimationFrame', 'cancelAnimationFrame', 'performance'] })
    const { seek, play } = setup({ positionMs: 58_000, playing: true })
    play.mockClear()
    const touch = { pointerType: 'touch' }
    pointer(surface(), 'pointerdown', 300, touch)
    vi.advanceTimersByTime(16)
    pointer(surface(), 'pointermove', 250, touch)
    vi.advanceTimersByTime(16)
    pointer(surface(), 'pointermove', 200, touch)
    pointer(surface(), 'pointerup', 200, touch)
    vi.advanceTimersByTime(4 * MOMENTUM_TAU_MS)
    expect(seek.mock.calls).toEqual([[LENGTH_MS]])
    expect(play).not.toHaveBeenCalled()
  })

  it('a tap while playing leaves playback alone', async () => {
    const { engine, play, pause, spies } = setup({ playing: true })
    await expect.poll(() => engine.getState().playing).toBe(true)
    play.mockClear()
    pointer(surface(), 'pointerdown', 200)
    pointer(surface(), 'pointermove', 203)
    pointer(surface(), 'pointerup', 203)
    await expect.poll(() => spies.onTap.mock.calls.length).toBe(1)
    expect(pause).not.toHaveBeenCalled()
    expect(play).not.toHaveBeenCalled()
    expect(engine.getState().playing).toBe(true)
  })

  it('a drag that gives way to a pinch seeks nothing', async () => {
    const { seek, spies, pinches } = setup()
    pointer(surface(), 'pointerdown', 200)
    pointer(surface(), 'pointermove', 300)
    await expect.poll(viewStart).toBe(17_000)
    pinches.current += 1
    pointer(surface(), 'pointermove', 350)
    await expect.poll(viewStart).toBe(18_000)
    pointer(surface(), 'pointerup', 350)
    expect(seek).not.toHaveBeenCalled()
    expect(spies.onTap).not.toHaveBeenCalled()
  })

  it('a drag pauses playback and resumes it from the new spot', async () => {
    const { engine, seek, play, pause } = setup({ playing: true })
    await expect.poll(() => engine.getState().playing).toBe(true)
    play.mockClear()
    pointer(surface(), 'pointerdown', 200)
    expect(pause).not.toHaveBeenCalled()
    pointer(surface(), 'pointermove', 180)
    await expect.poll(() => pause.mock.calls.length).toBe(1)
    await expect.poll(() => engine.getState().playing).toBe(false)
    pointer(surface(), 'pointermove', 150)
    pointer(surface(), 'pointerup', 150)
    await expect.poll(() => engine.getState().playing).toBe(true)
    await expect.poll(() => seek.mock.calls).toEqual([[20_500]])
    await expect.poll(() => play.mock.calls.length).toBe(1)
    expect(seek.mock.invocationCallOrder[0]!).toBeLessThan(play.mock.invocationCallOrder[0]!)
  })

  it('a tap on a loop selects it; a tap outside deselects', async () => {
    const { seek, spies } = setup({ loops: [A, B] })
    pointer(surface(), 'pointerdown', xAt(19_500, 20_000))
    pointer(surface(), 'pointerup', xAt(19_500, 20_000))
    await expect.poll(() => spies.onTap.mock.lastCall).toEqual([19_500])
    await expect.element(page.getByRole('slider', { name: LOOP_END })).toBeInTheDocument()

    pointer(surface(), 'pointerdown', xAt(18_500, 20_000))
    pointer(surface(), 'pointerup', xAt(18_500, 20_000))
    await expect.poll(() => spies.onTap.mock.lastCall).toEqual([18_500])
    await expect.poll(() => page.getByRole('slider', { name: LOOP_END }).elements()).toHaveLength(0)
    expect(seek).not.toHaveBeenCalled()
  })

  it("the selected loop's handles show grab tabs just outside its edges", async () => {
    setup({ loops: [A, B], selected: 'a' })
    await expect.element(page.getByRole('slider', { name: LOOP_END })).toBeInTheDocument()
    const box = () => waveform().getBoundingClientRect()
    const grip = (edge: 'start' | 'end') =>
      document.querySelector(`[data-handle="${edge}"] [data-grip]`)!.getBoundingClientRect()

    await expect
      .poll(() => grip('start').right - box().left)
      .toBeLessThanOrEqual(xAt(A.startMs, 20_000) + 1)
    await expect
      .poll(() => grip('end').left - box().left)
      .toBeGreaterThanOrEqual(xAt(A.endMs, 20_000) - 1)
  })

  it('draws a visible playhead line at the center', async () => {
    setup()
    const line = await vi.waitUntil(() => waveform().querySelector<HTMLElement>('[data-playhead]'))
    await expect.poll(() => getComputedStyle(line).backgroundColor).not.toBe('rgba(0, 0, 0, 0)')
    await expect.poll(() => getComputedStyle(line).backgroundColor).not.toBe('transparent')
  })

  it('a tap on the seam selects the loop starting there', async () => {
    const { spies } = setup({ loops: [A, B] })
    pointer(surface(), 'pointerdown', xAt(20_500, 20_000))
    pointer(surface(), 'pointerup', xAt(20_500, 20_000))
    await expect.poll(() => spies.onTap.mock.lastCall).toEqual([20_500])
    await expect
      .element(page.getByRole('slider', { name: LOOP_END }))
      .toHaveAttribute('aria-valuetext', 'B part end, 0:23')
  })

  it("a tap on a handle's target just outside the selected loop deselects it", async () => {
    const { spies } = setup({ loops: [A, B], selected: 'a' })
    const handle = page.getByRole('slider', { name: LOOP_START }).element()
    pointer(handle, 'pointerdown', xAt(18_900, 20_000))
    pointer(handle, 'pointerup', xAt(18_900, 20_000))
    await expect.poll(() => spies.onTap.mock.lastCall).toEqual([18_900])
    await expect.poll(() => page.getByRole('slider', { name: LOOP_END }).elements()).toHaveLength(0)
    expect(spies.onCommit).not.toHaveBeenCalled()
  })

  it('a tap on the seam over the earlier loop’s end handle selects the later loop', async () => {
    const { spies } = setup({ loops: [A, B], selected: 'a' })
    const handle = page.getByRole('slider', { name: LOOP_END }).element()
    pointer(handle, 'pointerdown', xAt(20_500, 20_000))
    pointer(handle, 'pointerup', xAt(20_500, 20_000))
    await expect.poll(() => spies.onTap.mock.lastCall).toEqual([20_500])
    await expect
      .element(page.getByRole('slider', { name: LOOP_END }))
      .toHaveAttribute('aria-valuetext', 'B part end, 0:23')
  })

  it("a drag on a loop's body scrolls and does not move it", async () => {
    const { seek, spies } = setup({ loops: [A, B], selected: 'a' })
    drag(surface(), xAt(19_500, 20_000), xAt(19_500, 20_000) - 50)
    await expect.poll(() => seek.mock.calls).toEqual([[20_500]])
    expect(spies.onDraft).not.toHaveBeenCalled()
    expect(spies.onCommit).not.toHaveBeenCalled()
    expect(spies.onTap).not.toHaveBeenCalled()
  })

  it("the selected loop's end handle stops flush at the next loop", async () => {
    const first = { ...A, endMs: 19_800 }
    const second = { ...B, startMs: 20_000 }
    const { seek, spies } = setup({ positionMs: 19_500, loops: [first, second], selected: 'a' })
    const handle = page.getByRole('slider', { name: LOOP_END }).element()
    const from = xAt(19_800, 19_500)
    pointer(handle, 'pointerdown', from)
    pointer(handle, 'pointermove', from + 50)
    pointer(handle, 'pointermove', from + 100)
    pointer(handle, 'pointerup', from + 100)
    await expect
      .poll(() => spies.onCommit.mock.calls)
      .toEqual([[{ id: 'a', startMs: 19_000, endMs: 20_000 }]])
    expect(seek).not.toHaveBeenCalled()
  })

  it('Alt drops the snap to the playhead but keeps the snap to the room', async () => {
    const first = { ...A, endMs: 19_800 }
    const second = { ...B, startMs: 20_000 }
    const { spies } = setup({ positionMs: 19_500, loops: [first, second], selected: 'a' })
    const handle = () => page.getByRole('slider', { name: LOOP_END }).element()
    const end = (ms: number, altKey: boolean) => {
      const from = xAt(19_800, 19_500)
      pointer(handle(), 'pointerdown', from, { altKey })
      pointer(handle(), 'pointermove', xAt(ms, 19_500) + 20, { altKey })
      pointer(handle(), 'pointermove', xAt(ms, 19_500), { altKey })
      pointer(handle(), 'pointerup', xAt(ms, 19_500), { altKey })
    }
    end(19_530, false)
    await expect.poll(() => spies.onCommit.mock.calls.at(-1)?.[0].endMs).toBe(19_500)
    end(19_530, true)
    await expect.poll(() => spies.onCommit.mock.calls.at(-1)?.[0].endMs).toBe(19_530)
    end(19_970, true)
    await expect.poll(() => spies.onCommit.mock.calls.at(-1)?.[0].endMs).toBe(20_000)
  })

  it('buzzes once as a handle snaps onto the playhead, and again on the next snap', async () => {
    setup({ positionMs: 19_500, loops: [A], selected: 'a' })
    const handle = page.getByRole('slider', { name: LOOP_END }).element()
    pointer(handle, 'pointerdown', xAt(20_500, 19_500))
    pointer(handle, 'pointermove', xAt(20_000, 19_500))
    expect(tap).not.toHaveBeenCalled()
    pointer(handle, 'pointermove', xAt(19_530, 19_500))
    expect(tap).toHaveBeenCalledTimes(1)
    pointer(handle, 'pointermove', xAt(19_510, 19_500))
    expect(tap).toHaveBeenCalledTimes(1)
    pointer(handle, 'pointermove', xAt(19_800, 19_500))
    pointer(handle, 'pointermove', xAt(19_520, 19_500))
    expect(tap).toHaveBeenCalledTimes(2)
    pointer(handle, 'pointerup', xAt(19_520, 19_500))
  })

  it('a handle held at the edge pans by moving the playhead', async () => {
    const { seek, spies } = setup({ positionMs: 19_500, loops: [A], selected: 'a' })
    const handle = page.getByRole('slider', { name: LOOP_END }).element()
    const from = xAt(20_500, 19_500)
    pointer(handle, 'pointerdown', from)
    pointer(handle, 'pointermove', from + 50)
    pointer(handle, 'pointermove', WIDTH_PX - 2)
    await expect.poll(() => seek.mock.calls.length).toBeGreaterThan(1)
    expect(seek.mock.calls[0]![0]).toBeGreaterThan(19_500)
    expect(seek.mock.calls.at(-1)![0]).toBeGreaterThan(seek.mock.calls[0]![0])
    pointer(handle, 'pointerup', WIDTH_PX - 2)
    await expect.poll(() => spies.onCommit.mock.calls.length).toBe(1)
  })

  it('a press that catches a momentum scroll takes over from where it got to', async () => {
    vi.useFakeTimers({ toFake: ['requestAnimationFrame', 'cancelAnimationFrame', 'performance'] })
    const { seek } = setup({ positionMs: 20_000 })
    // act commits each render before it returns. A poll would advance the faked frames.
    const touch = { pointerType: 'touch' }
    await act(async () => {
      pointer(surface(), 'pointerdown', 300, touch)
      vi.advanceTimersByTime(16)
      pointer(surface(), 'pointermove', 250, touch)
      vi.advanceTimersByTime(16)
      pointer(surface(), 'pointermove', 200, touch)
      pointer(surface(), 'pointerup', 200, touch)
      vi.advanceTimersByTime(MOMENTUM_TAU_MS)
    })
    const caughtStart = viewStart()
    expect(caughtStart).toBeGreaterThan(19_000)
    await act(async () => {
      pointer(surface(), 'pointerdown', 200)
      pointer(surface(), 'pointermove', 150)
    })
    expect(viewStart()).toBeCloseTo(caughtStart + 500, 0)
    await act(async () => {
      pointer(surface(), 'pointerup', 150)
      vi.advanceTimersByTime(4 * MOMENTUM_TAU_MS)
    })
    expect(seek).toHaveBeenCalledTimes(1)
    expect(seek.mock.calls[0]![0]).toBeCloseTo(caughtStart + 2000 + 500, 0)
  })

  it("tapping the selected loop's name tab opens a text field named Loop name; Enter commits; Escape cancels", async () => {
    const { spies } = setup({ loops: [A, B], selected: 'a' })
    await page.getByRole('button', { name: 'A part' }).click()
    const field = page.getByRole('textbox', { name: LOOP_NAME })
    await expect.element(field).toHaveValue('A part')
    await field.fill('Intro')
    await userEvent.keyboard('{Enter}')
    await expect.poll(() => spies.onRenameCommit.mock.calls).toEqual([['a', 'Intro']])
    await expect.poll(() => page.getByRole('textbox').elements()).toHaveLength(0)

    await page.getByRole('button', { name: 'A part' }).click()
    await field.fill('Outro')
    await userEvent.keyboard('{Escape}')
    await expect.poll(() => page.getByRole('textbox').elements()).toHaveLength(0)
    await expect.poll(() => spies.onRenameCancel.mock.calls.length).toBe(1)
    expect(spies.onRenameCommit).toHaveBeenCalledTimes(1)
  })

  it('keeps the name field inside the waveform near its right edge', async () => {
    const late: WaveformLoop = { ...B, startMs: 21_500, endMs: 23_000 }
    setup({ loops: [A, late], selected: 'b' })
    await page.getByRole('button', { name: 'B part' }).click()
    const field = page.getByRole('textbox', { name: LOOP_NAME })
    await expect.element(field).toBeVisible()
    await expect
      .poll(
        () =>
          field.element().getBoundingClientRect().right - waveform().getBoundingClientRect().right,
      )
      .toBeLessThanOrEqual(0.5)
  })

  it.each([
    ['mid-view', 20_000],
    ['at the right edge', 21_500],
  ])(
    "a short selected loop's name tab takes touches across the whole target %s",
    async (_, startMs) => {
      stampAxes({ density: 'touch' })
      // 16 px wide at this scale, far under the touch target.
      const short: WaveformLoop = { ...A, startMs, endMs: startMs + 160 }
      setup({ loops: [short], selected: 'a' })
      const tab = page.getByRole('button', { name: 'A part' })
      await expect.element(tab).toBeInTheDocument()
      const bounds = waveform().getBoundingClientRect()
      const box = tab.element().getBoundingClientRect()
      const center = { x: box.left + box.width / 2, y: box.top + box.height / 2 }
      const reach = 21
      const points = [
        [center.x - reach, center.y],
        [center.x + reach, center.y],
        [center.x, center.y - reach],
        [center.x, center.y + reach],
      ].filter(([x]) => x! < bounds.right)
      expect(points.length).toBeGreaterThanOrEqual(3)
      for (const [x, y] of points) {
        expect(document.elementFromPoint(x!, y!)?.closest('[data-name-tab]')).toBe(tab.element())
      }
      expect(waveform().scrollWidth).toBeLessThanOrEqual(waveform().clientWidth)
    },
  )

  it('opens the name field empty for an unnamed loop and commits it empty', async () => {
    const unnamed: WaveformLoop = { ...A, name: 'Loop 0:19', label: null }
    const { spies } = setup({ loops: [unnamed, B], selected: 'a' })
    await page.getByRole('button', { name: 'Loop 0:19' }).click()
    const field = page.getByRole('textbox', { name: LOOP_NAME })
    await expect.element(field).toHaveValue('')
    ;(field.element() as HTMLElement).focus()
    await userEvent.keyboard('{Enter}')
    await expect.poll(() => spies.onRenameCommit.mock.calls).toEqual([['a', '']])
  })
})
