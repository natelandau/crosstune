import { expect, it } from 'vitest'
import { firstChoices, leftInColumns } from './columnChoices'
import type { FoundTable } from './importPages'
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
