import { expect, it } from 'vitest'
import { readRows } from './cells'

it('reads the cells of a table only once', () => {
  const rows = [['Lost Girl', 'A'], ['-'], ['Sally Ann']]
  const read = readRows(rows)
  expect(read.map(({ index }) => index)).toEqual([0, 2])
  expect(readRows(rows)).toBe(read)
})
