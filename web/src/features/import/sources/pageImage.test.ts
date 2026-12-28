import { expect, it } from 'vitest'
import { pageSize } from './pageImage'

const LONGEST_EDGE = 2576
const MOST_SQUARES = 4784

it.each([
  ['a small screenshot', 800, 600],
  ['a phone photo', 4032, 3024],
  ['an upright phone photo', 3024, 4032],
  ['a square', 6000, 6000],
  ['a square at the edge limit', LONGEST_EDGE, LONGEST_EDGE],
  ['a long screenshot', 1170, 12_000],
  ['a thin strip', 9000, 2],
])('pageImage stays within both limits: %s', (_, width, height) => {
  const size = pageSize({ width, height })
  expect(Math.max(size.width, size.height)).toBeLessThanOrEqual(LONGEST_EDGE)
  expect(Math.ceil(size.width / 28) * Math.ceil(size.height / 28)).toBeLessThanOrEqual(MOST_SQUARES)
  expect(Math.min(size.width, size.height)).toBeGreaterThanOrEqual(1)
  // As large as the limits allow, and never larger than the photo.
  const fits = Math.max(width, height) <= LONGEST_EDGE && width * height < 3_000_000
  if (fits) expect(size).toEqual({ width, height })
  else if (height > 2) expect(size.width / size.height).toBeCloseTo(width / height, 1)
})
