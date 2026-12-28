import { expect, it } from 'vitest'
import { firstChoices, leftInColumns, reviewOfColumns } from './columnChoices'
import type { FoundTable } from './importPages'
import { IMPORT_LIMIT } from './review/reviewModel'
import { changeColumnTarget } from './table/columns'

const table = (rows: string[][]): FoundTable => ({
  rows,
  fromMarkdown: false,
  date1904: false,
  otherTunes: [],
})

it('counts the columns that wait for an instrument, and one for a missing title', () => {
  const found = table([
    ['Tune', 'Tuning'],
    ['Lost Girl', 'AEAE'],
  ])
  const choices = firstChoices(found, new Set())
  expect(leftInColumns(choices)).toBe(1)
  const columns = changeColumnTarget(choices.columns, 0, 'dont_import')
  expect(leftInColumns({ ...choices, columns })).toBe(2)
})

it('counts the tunes past the limit, and none for a row with no tune', () => {
  const rows = Array.from({ length: IMPORT_LIMIT + 2 }, (_, index) => [`Tune ${index}`])
  const found = table([['Tune'], ['1.'], ...rows, ['2.']])
  const choices = firstChoices(found, new Set())
  const { tunes, unreadCount } = reviewOfColumns(
    { name: 'columns', source: 'file', table: found, choices },
    choices,
  )
  expect(tunes).toHaveLength(IMPORT_LIMIT)
  expect(unreadCount).toBe(2)
})
