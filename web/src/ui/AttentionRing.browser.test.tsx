import { act } from '@testing-library/react'
import { MotionConfig } from 'motion/react'
import { expect, it } from 'vitest'
import { page } from 'vitest/browser'
import { holdMotionClock, motionFrames } from '../test/motionClock'
import { renderWithProviders } from '../test/render'
import { FIRST_RUN_MOTION } from '../theme/motion'
import { AttentionRing } from './AttentionRing'

const PULSE_MS = FIRST_RUN_MOTION.ringPulse * 1000
const control = () => page.getByRole('button', { name: 'Record' })
const ring = page.getByTestId('attention-ring')

it.each([2, 3])('plays %i pulses, then stops', async (repeats) => {
  holdMotionClock()
  renderWithProviders(
    <AttentionRing active repeats={repeats}>
      <button type="button">Record</button>
    </AttentionRing>,
  )
  await expect.element(control()).toBeVisible()
  await expect.element(ring).toBeInTheDocument()
  await act(async () => motionFrames((repeats - 0.5) * PULSE_MS))
  await expect.element(ring).toBeInTheDocument()
  await act(async () => motionFrames(PULSE_MS))
  await expect.element(ring).not.toBeInTheDocument()
})

it('plays no pulse under reduced motion', async () => {
  holdMotionClock()
  renderWithProviders(
    <MotionConfig reducedMotion="always">
      <AttentionRing active repeats={3}>
        <button type="button">Record</button>
      </AttentionRing>
    </MotionConfig>,
  )
  await expect.element(control()).toBeVisible()
  await act(async () => motionFrames(PULSE_MS))
  // The clock is held, so nothing can draw the ring after this point.
  expect(ring.query()).toBeNull()
})
