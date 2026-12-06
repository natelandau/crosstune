import { useReducedMotionConfig } from 'motion/react'
import { useEffect, useState } from 'react'
import { usePageArrived } from './pageArrival'
import { stepsPassedAt } from './timeline'

/**
 * Count how many of `steps` (ms after `isRunning` last turned on, read from `clock`) have
 * passed. The count starts from zero each time `isRunning` turns on, holds while it is off, and
 * re-renders once per step, never per frame. Under reduced motion it reports every step at once.
 */
export function useStepsPassed(
  isRunning: boolean,
  steps: readonly number[],
  clock: () => number,
): number {
  const reduceMotion = useReducedMotionConfig() ?? false
  const [run, setRun] = useState<{ start: number; stepsPassed: number } | null>(null)
  const [wasRunning, setWasRunning] = useState(false)
  if (isRunning !== wasRunning) {
    setWasRunning(isRunning)
    if (isRunning) setRun({ start: clock(), stepsPassed: 0 })
  }

  useEffect(() => {
    if (reduceMotion || !isRunning || run === null) return
    const next = steps[run.stepsPassed]
    if (next === undefined) return
    const timer = setTimeout(
      // The timer waits for the next step, so it counts as reached even if the clock lags.
      () =>
        setRun({
          start: run.start,
          stepsPassed: Math.max(run.stepsPassed + 1, stepsPassedAt(steps, clock() - run.start)),
        }),
      Math.max(0, next - (clock() - run.start)),
    )
    return () => clearTimeout(timer)
  }, [clock, isRunning, reduceMotion, run, steps])

  return reduceMotion ? steps.length : (run?.stepsPassed ?? 0)
}

/**
 * Track how many of `steps` (ms after the page arrives, read from `clock`) have passed, so a
 * drawing moves through its steps each time its page arrives, including a page that comes back
 * while it was leaving. Under reduced motion it reports every step at once.
 */
export function usePageStepsPassed(steps: readonly number[], clock: () => number): number {
  return useStepsPassed(usePageArrived(), steps, clock)
}
