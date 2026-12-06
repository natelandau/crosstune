import { useMemo } from 'react'
import { useStepsPassed } from './useStepsPassed'

/**
 * Track how long a drawn recorder has run, in whole `intervalMs` steps read from `clock` (ms),
 * up to `limitMs`. It starts from zero each time `isRunning` turns on, holds its value while
 * off, and re-renders once per step, never per frame. Under reduced motion it reports `limitMs`
 * at once, the finished state.
 */
export function useLiveElapsed({
  isRunning,
  clock,
  intervalMs,
  limitMs,
}: {
  isRunning: boolean
  clock: () => number
  intervalMs: number
  limitMs: number
}): number {
  // The last step is reached on the first whole interval at or past the limit, which it then reads as.
  const steps = useMemo(
    () =>
      Array.from(
        { length: Math.ceil(limitMs / intervalMs) },
        (_, index) => (index + 1) * intervalMs,
      ),
    [intervalMs, limitMs],
  )
  return Math.min(limitMs, useStepsPassed(isRunning, steps, clock) * intervalMs)
}
