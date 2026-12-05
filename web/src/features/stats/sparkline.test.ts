import { describe, expect, it } from 'vitest'
import { monotonePath } from './sparkline'

const WIDTH = 120
const HEIGHT = 36

/** Every number in a path, as x and y pairs. */
function points(path: string): { x: number; y: number }[] {
  const numbers = (path.match(/-?\d+(\.\d+)?/g) ?? []).map(Number)
  const pairs: { x: number; y: number }[] = []
  for (let i = 0; i + 1 < numbers.length; i += 2) pairs.push({ x: numbers[i]!, y: numbers[i + 1]! })
  return pairs
}

describe('monotonePath', () => {
  it.each([
    ['a rise and a fall', [0, 4, 12, 3, 0, 7]],
    ['a sharp spike', [0, 0, 20, 0, 0]],
    ['a steady climb', [1, 2, 3, 5, 8, 13, 21]],
    ['a plateau after a jump', [0, 10, 10, 10, 1]],
    ['two values', [3, 9]],
  ])('keeps every control point between the baseline and the top for %s', (_, values) => {
    const { line, area } = monotonePath(values, WIDTH, HEIGHT)
    for (const point of [...points(line), ...points(area)]) {
      expect(point.y).toBeGreaterThanOrEqual(0)
      expect(point.y).toBeLessThanOrEqual(HEIGHT)
      expect(point.x).toBeGreaterThanOrEqual(0)
      expect(point.x).toBeLessThanOrEqual(WIDTH)
    }
  })

  it.each([
    ['all zeros', [0, 0, 0, 0], HEIGHT],
    ['one value', [5], 0],
    ['one zero', [0], HEIGHT],
  ])('draws a valid flat line for %s', (_, values, y) => {
    const { line, area } = monotonePath(values, WIDTH, HEIGHT)
    expect(line).not.toMatch(/NaN|Infinity/)
    expect(area).not.toMatch(/NaN|Infinity/)
    expect(line).toMatch(/^M/)
    expect(area).toMatch(/Z$/)
    expect(new Set(points(line).map((point) => point.y))).toEqual(new Set([y]))
  })

  it('draws nothing for no values', () => {
    expect(monotonePath([], WIDTH, HEIGHT)).toEqual({ line: '', area: '' })
  })
})
