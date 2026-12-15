import { describe, expect, it } from 'vitest'
import { dragAxis } from './pointer'

describe('dragAxis', () => {
  it.each([
    { dx: 0, dy: 0, axis: null },
    { dx: 5, dy: -5, axis: null },
    { dx: 12, dy: 3, axis: 'sideways' },
    { dx: -12, dy: 11, axis: 'sideways' },
    { dx: 3, dy: 12, axis: 'vertical' },
    { dx: -10, dy: -10, axis: 'vertical' },
  ])('a move of ($dx, $dy) is $axis', ({ dx, dy, axis }) => {
    expect(dragAxis(dx, dy)).toBe(axis)
  })
})
