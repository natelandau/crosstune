/**
 * Count the steps of an illustration's timeline at or before `elapsedMs`, so a drawing reads
 * the step count it has reached from elapsed time alone.
 */
export function stepsPassedAt(steps: readonly number[], elapsedMs: number): number {
  return steps.filter((step) => step <= elapsedMs).length
}

/** Read the page's monotonic clock, the default clock of every timed walkthrough drawing. */
export const performanceClock = (): number => performance.now()
