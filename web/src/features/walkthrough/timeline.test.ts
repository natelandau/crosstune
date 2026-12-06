import { describe, expect, it } from 'vitest'
import { stepsPassedAt } from './timeline'

describe('stepsPassedAt', () => {
  it.each([
    [0, 0],
    [799, 0],
    [800, 1],
    [5000, 2],
  ])('counts the steps at or before %i ms as %i', (elapsedMs, stepsPassed) => {
    expect(stepsPassedAt([800, 2100], elapsedMs)).toBe(stepsPassed)
  })
})
