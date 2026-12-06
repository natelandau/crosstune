import { prefersReducedMotion } from 'motion/react'
import { cdp } from 'vitest/browser'
import { expect, onTestFinished } from 'vitest'

/**
 * Wait until both the page and Motion report `reduce`. Motion keeps the preference in module
 * state that a media change event updates later, and a component reads it once as it mounts, so
 * a test that mounts before the event fires gets the previous test's setting.
 */
async function settleReducedMotion(reduce: boolean): Promise<void> {
  await expect.poll(() => matchMedia('(prefers-reduced-motion: reduce)').matches).toBe(reduce)
  // Null until Motion first reads the preference, which then reads the page's current value.
  await expect.poll(() => prefersReducedMotion.current ?? reduce).toBe(reduce)
}

/** Emulates `prefers-reduced-motion: reduce` until the test ends. */
export async function emulateReducedMotion(): Promise<void> {
  await cdp().send('Emulation.setEmulatedMedia', {
    features: [{ name: 'prefers-reduced-motion', value: 'reduce' }],
  })
  onTestFinished(async () => {
    await cdp().send('Emulation.setEmulatedMedia', { features: [] })
    await settleReducedMotion(false)
  })
  await settleReducedMotion(true)
}
