import { describe, expect, it } from 'vitest'
import { exportItemsLabel } from './keptDataCopy'

describe('exportItemsLabel', () => {
  it.each([
    [1, 'Export 1 Item'],
    [2, 'Export 2 Items'],
    [12, 'Export 12 Items'],
  ])('labels %i items', (count, label) => {
    expect(exportItemsLabel(count)).toBe(label)
  })
})
