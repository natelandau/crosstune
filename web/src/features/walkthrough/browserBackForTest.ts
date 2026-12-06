import { cleanup } from '@testing-library/react'
import { expect, onTestFinished } from 'vitest'

/**
 * Unmount at the end of the test and wait until the walkthrough's history entry is gone, so no
 * history move it started finishes in the next test. Returns the history state before the test.
 */
export function settleHistoryAfterTest(): unknown {
  const stateBefore: unknown = history.state
  onTestFinished(async () => {
    cleanup()
    await expect.poll(() => history.state).toEqual(stateBefore)
  })
  return stateBefore
}
