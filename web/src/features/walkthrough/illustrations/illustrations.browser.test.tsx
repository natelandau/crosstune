import { SPEED_BADGE } from '../../../ui/player/playerToolCopy'
import { act, renderHook } from '@testing-library/react'
import { MotionConfig } from 'motion/react'
import type { ReactNode } from 'react'
import { expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { renderWithProviders } from '../../../test/render'
import { emulateReducedMotion } from '../../../test/reducedMotion'
import { pollStill } from '../../../test/stillPoll'
import { WALKTHROUGH_STEP_TIMES_MS } from '../../../theme/motion'
import { filterProgress, listedTunes, SAMPLE_TUNES } from '../sample'
import { usePageStepsPassed } from '../useStepsPassed'
import { useLiveElapsed } from '../useLiveElapsed'
import { NEW_SAMPLE_RECORDING } from '../sampleRecording'
import { loopChipLabel, SAMPLE_PRACTICE } from '../samplePractice'
import { semitonesRaised } from '../walkthroughCopy'
import { FilterIllustration } from './FilterIllustration'
import { PracticeIllustration } from './PracticeIllustration'
import { RecordingIllustration } from './RecordingIllustration'
import { SampleLoopsControl } from './SampleLoopsControl'

const STEPS = WALKTHROUGH_STEP_TIMES_MS.keyAndTuning

it.each([0, STEPS.length])(
  'narrows the list at each filter step: %i steps passed',
  async (stepsPassed) => {
    renderWithProviders(<FilterIllustration stepsPassed={stepsPassed} />)
    const listed = new Set(listedTunes(filterProgress(stepsPassed).filter).map((tune) => tune.name))
    for (const tune of SAMPLE_TUNES) {
      const row = page.getByText(tune.name, { exact: true })
      if (listed.has(tune.name)) await expect.element(row).toBeVisible()
      else await expect.element(row).not.toBeVisible()
    }
  },
)

it('advances one step at each time of the clock', async () => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  let now = 0
  const clock = () => now
  const { result } = renderHook(() => usePageStepsPassed(STEPS, clock))
  expect(result.current).toBe(0)
  for (const [index, step] of STEPS.entries()) {
    act(() => {
      now = step
      vi.advanceTimersByTime(step - (STEPS[index - 1] ?? 0))
    })
    await pollStill(() => result.current).toBe(index + 1)
  }
})

it('shows the finished state under reduced motion', async () => {
  await emulateReducedMotion()
  const { result } = renderHook(() => usePageStepsPassed(STEPS, () => 0), {
    wrapper: ({ children }: { children: ReactNode }) => (
      <MotionConfig reducedMotion="always">{children}</MotionConfig>
    ),
  })
  expect(result.current).toBe(STEPS.length)
})

/** The room a walkthrough page gives its illustration, which the tune card fits itself to. */
function Room({ children }: { children: ReactNode }) {
  return <div className="h-[400px] w-[432px]">{children}</div>
}

it('saves the recording and links the tune by the last step', async () => {
  const { rerender } = renderWithProviders(
    <Room>
      <RecordingIllustration stepsPassed={0} />
    </Room>,
  )
  const recordButton = page.getByTestId('walkthrough-record-button')
  await expect.element(recordButton).toBeVisible()
  await expect.element(recordButton).toHaveAttribute('data-state', 'ready')
  await expect.element(page.getByText(NEW_SAMPLE_RECORDING.title)).not.toBeVisible()

  rerender(
    <Room>
      <RecordingIllustration stepsPassed={WALKTHROUGH_STEP_TIMES_MS.recording.length} />
    </Room>,
  )
  await expect.element(page.getByText(NEW_SAMPLE_RECORDING.title)).toBeVisible()
  await expect
    .element(page.getByTestId('walkthrough-linked-tune'))
    .toHaveAttribute('data-state', 'chosen')
})

it('advances the recorder one level interval at each step of the clock, up to its length', async () => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  const intervalMs = 100
  const limitMs = 250
  let now = 0
  const clock = () => now
  const { result } = renderHook(() =>
    useLiveElapsed({ isRunning: true, clock, intervalMs, limitMs }),
  )
  expect(result.current).toBe(0)
  for (const expected of [100, 200, 250]) {
    act(() => {
      now += intervalMs
      vi.advanceTimersByTime(intervalMs)
    })
    await pollStill(() => result.current).toBe(expected)
  }
})

it('slows, raises, and loops by the last step', async () => {
  const { rerender } = renderWithProviders(
    <Room>
      <PracticeIllustration stepsPassed={0} />
    </Room>,
  )
  const speed = page.getByTestId('walkthrough-speed-readout')
  const pitch = page.getByTestId('walkthrough-pitch-readout')
  const bracket = page.getByTestId('walkthrough-loop-bracket')
  await expect.element(speed).toHaveTextContent(SPEED_BADGE(100))
  await expect.element(pitch).toHaveTextContent(semitonesRaised(0))
  await expect.element(bracket).toHaveAttribute('data-state', 'off')

  rerender(
    <Room>
      <PracticeIllustration stepsPassed={WALKTHROUGH_STEP_TIMES_MS.practice.length} />
    </Room>,
  )
  await expect.element(speed).toHaveTextContent(SPEED_BADGE(SAMPLE_PRACTICE.slowedSpeedPercent))
  await expect.element(pitch).toHaveTextContent(semitonesRaised(SAMPLE_PRACTICE.raisedSemitones))
  await expect.element(bracket).toHaveAttribute('data-state', 'on')
})

/** The RGB a canvas paints for `color`, so colors compare however the browser writes them. */
function paintedRgb(color: string): number[] {
  const context = document.createElement('canvas').getContext('2d')!
  context.fillStyle = color
  context.fillRect(0, 0, 1, 1)
  return [...context.getImageData(0, 0, 1, 1).data.slice(0, 3)]
}

it("draws the repeated loop's bars in the loop's color", async () => {
  renderWithProviders(
    <Room>
      <PracticeIllustration stepsPassed={WALKTHROUGH_STEP_TIMES_MS.practice.length} />
    </Room>,
  )
  const bracket = page.getByTestId('walkthrough-loop-bracket')
  await expect.element(bracket).toHaveAttribute('data-state', 'on')
  const loopColor = paintedRgb(getComputedStyle(bracket.element()).borderLeftColor)
  const overlay = bracket.element().parentElement!.querySelectorAll('canvas')[1]!
  // The first painted column inside the loop's stretch, halfway down.
  const loopPixel = () => {
    const scale = window.devicePixelRatio || 1
    const context = overlay.getContext('2d')!
    const y = Math.floor((overlay.clientHeight / 2) * scale)
    const from = Math.ceil(overlay.clientWidth * SAMPLE_PRACTICE.repeatedSpan.start * scale)
    const to = Math.floor(overlay.clientWidth * SAMPLE_PRACTICE.repeatedSpan.end * scale)
    for (let x = from; x < to; x++) {
      const [red, green, blue, alpha] = context.getImageData(x, y, 1, 1).data
      if (alpha === 255) return [red, green, blue]
    }
    return null
  }
  await expect.poll(loopPixel).toEqual(loopColor)
})

it.each([
  { width: 432, stacked: false },
  { width: 140, stacked: true },
])('lays the loop chips in a row while they fit: $width px', async ({ width, stacked }) => {
  renderWithProviders(
    <div style={{ width }}>
      <SampleLoopsControl isLooping={false} />
    </div>,
  )
  const [first, second] = SAMPLE_PRACTICE.loops.map((loop) =>
    page.getByText(loopChipLabel(loop)).element(),
  )
  await expect
    .poll(() => second!.getBoundingClientRect().top > first!.getBoundingClientRect().top)
    .toBe(stacked)
})
