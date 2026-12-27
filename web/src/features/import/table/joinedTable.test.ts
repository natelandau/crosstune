import { expect, test } from 'vitest'
import { CellCounter } from '../readLimits'
import { JoinedTable } from './joinedTable'

function join(...tables: string[][][]): string[][] {
  const joined = new JoinedTable(new CellCounter('text'))
  for (const table of tables) joined.add(table)
  return joined.rows
}

test('columns with the same name in one table stay apart', () => {
  const rows = join(
    [
      ['Tune', 'Notes', 'Notes'],
      ['Lost Girl', 'a', 'b'],
    ],
    [
      ['Notes', 'Tune', 'Notes'],
      ['c', 'Lost Boy', 'd'],
    ],
  )
  expect(rows).toEqual([
    ['Tune', 'Notes', 'Notes'],
    ['Lost Girl', 'a', 'b'],
    ['Lost Boy', 'c', 'd'],
  ])
})

test('a row that no longer repeats all the names gives values to its columns', () => {
  const names = ['Track', 'Key']
  // Once Stars is a column too, most values of Track are words, so it can hold the titles.
  const rows = join([names, names, names, ['1', 'G']], [['Stars'], ['5']], [['Name'], ['Lost Boy']])
  expect(rows[0]).toEqual(['Track', 'Key', 'Stars'])
  expect(rows.at(-1)).toEqual(['Lost Boy'])
})
