import { act } from '@testing-library/react'
import { Music } from 'lucide-react'
import { MotionConfig } from 'motion/react'
import type { ReactNode } from 'react'
import { expect, it, onTestFinished, vi } from 'vitest'
import { page } from 'vitest/browser'
import { holdMotionClock, motionFrames } from '../test/motionClock'
import { renderWithProviders } from '../test/render'
import { elementStill, pollStill } from '../test/stillPoll'
import { setTextSize, TEXT_SIZE_KEY } from '../theme/appearance'
import { FIRST_RUN_MOTION, WALKTHROUGH_MOTION } from '../theme/motion'
import { Button } from './Button'
import { EmptyState } from './EmptyState'
import { PLACEHOLDER_ROW_COUNT } from './emptyStateEntrance'
import { FirstRunContext } from './firstRunSignal'

const TITLE = 'No tunes yet'
const HINT = 'Add one to start.'
const ACTION = 'Add Tune'

function Empty() {
  return (
    <EmptyState
      icon={Music}
      title={TITLE}
      hint={HINT}
      action={<Button variant="primary" label={ACTION} />}
      placeholder="tune"
    />
  )
}

const title = () => page.getByRole('heading', { name: TITLE })
const hint = () => page.getByText(HINT)
const action = () => page.getByRole('button', { name: ACTION })
const rows = () => [...document.querySelectorAll<HTMLElement>('[data-placeholder-row]')]
const icon = () => document.querySelector('svg.lucide-music')
const opacity = (element: Element) => getComputedStyle(element).opacity

/** The whole entrance, from the first row's start to the last part's landing, in ms. */
const ENTRANCE_MS =
  (WALKTHROUGH_MOTION.arrival + (PLACEHOLDER_ROW_COUNT + 2) * WALKTHROUGH_MOTION.stagger) * 1000 +
  100

it('draws three placeholder rows in place of the icon', async () => {
  renderWithProviders(<Empty />)
  await expect.element(title()).toBeInTheDocument()
  await expect.poll(() => rows().length).toBe(3)
  expect(rows().every((row) => row.closest('[aria-hidden="true"]'))).toBe(true)
  expect(icon()).toBeNull()
})

it('holds its entrance while the walkthrough is open', async () => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  holdMotionClock()
  const tree = (walkthroughOpen: boolean) => (
    <FirstRunContext.Provider value={{ walkthroughOpen }}>
      <Empty />
    </FirstRunContext.Provider>
  )
  const { rerender } = renderWithProviders(tree(true))
  await elementStill(title()).toBeInTheDocument()
  await act(async () => {
    vi.advanceTimersByTime(2000)
    motionFrames(2000)
  })
  await pollStill(() => opacity(title().element())).toBe('0')

  rerender(tree(false))
  await act(async () => vi.advanceTimersByTime(FIRST_RUN_MOTION.settleDelayMs))
  await act(async () => motionFrames(ENTRANCE_MS))
  await pollStill(() => opacity(title().element())).toBe('1')
})

it('shows everything at once under reduced motion', async () => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  holdMotionClock()
  const reduced = ({ children }: { children: ReactNode }) => (
    <MotionConfig reducedMotion="always">{children}</MotionConfig>
  )
  renderWithProviders(reduced({ children: <Empty /> }))
  for (const part of [title(), hint(), action()]) {
    await pollStill(() => opacity(part.element())).toBe('1')
  }
  const rest = String(FIRST_RUN_MOTION.placeholderRest)
  await pollStill(() => rows().map(opacity)).toEqual([rest, rest, rest])
  await act(async () => {
    vi.advanceTimersByTime(FIRST_RUN_MOTION.settleDelayMs + 1500)
    motionFrames(FIRST_RUN_MOTION.settleDelayMs + 1500)
  })
  await pollStill(() => rows().map(opacity)).toEqual([rest, rest, rest])
})

it('hides the rows and shows the icon at the large text size', async () => {
  onTestFinished(() => {
    setTextSize('regular')
    localStorage.removeItem(TEXT_SIZE_KEY)
  })
  setTextSize('large')
  renderWithProviders(<Empty />)
  await expect.element(title()).toBeInTheDocument()
  await expect.poll(() => icon()).not.toBeNull()
  expect(rows()).toEqual([])
})

it('pulses the rows once they have entered', async () => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  holdMotionClock()
  renderWithProviders(<Empty />)
  await elementStill(title()).toBeInTheDocument()
  await act(async () => vi.advanceTimersByTime(FIRST_RUN_MOTION.settleDelayMs))
  // The rows learn they are on screen from an IntersectionObserver, a frame or more later, so
  // each read moves Motion's clock on until the pulse has had time to brighten them.
  await pollStill(() => {
    motionFrames(100)
    return Number(opacity(rows()[0]!))
  }).toBeGreaterThan(FIRST_RUN_MOTION.placeholderRest)
})
