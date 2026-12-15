import { act } from '@testing-library/react'
import { Music } from 'lucide-react'
import { MotionConfig } from 'motion/react'
import type { ReactNode } from 'react'
import { expect, it, onTestFinished, vi } from 'vitest'
import { page } from 'vitest/browser'
import { holdMotionClock, motionFrames } from '../test/motionClock'
import { renderWithProviders } from '../test/render'
import { pollStill } from '../test/stillPoll'
import { setTextSize, TEXT_SIZE_KEY } from '../theme/appearance'
import { FIRST_RUN_MOTION } from '../theme/motion'
import { Button } from './Button'
import { EmptyState } from './EmptyState'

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
