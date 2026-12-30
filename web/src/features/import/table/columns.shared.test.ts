import { describe, expect, test } from 'vitest'
import cases from '../../../../../fixtures/import/columns.json'
import type { Instrument } from '../../../api/vocabulary'
import { foundTuneFrom, type RowCase } from '../../../test/importCases'
import type { FoundTune } from '../foundTune'
import {
  changeColumnTarget,
  changeHeaderRow,
  chooseColumns,
  findHeaderRow,
  tunesFromTable,
} from './columns'
import { readMarkdownTable } from './markdownTable'
import type { ColumnTarget } from './targets'

type Change = { column: number; target: string } | { columnNames: boolean }

interface ColumnsCase {
  name: string
  rows?: string[][]
  text?: string
  instruments: string[]
  date1904?: boolean
  changes?: Change[]
  expected: {
    headerRow: number | null
    targets: string[]
    tunes: RowCase[]
    otherTunes?: RowCase[]
  }
}

const withoutSource = (tune: FoundTune): FoundTune => ({ ...tune, source: '' })

async function readCase(c: ColumnsCase) {
  const markdown = c.text === undefined ? null : await readMarkdownTable(c.text)
  const isMarkdown = markdown !== null
  const rows = markdown?.rows ?? c.rows
  if (!rows) throw new Error(`${c.name}: expected rows or a text with a Markdown table`)

  let headerRow = findHeaderRow(rows, isMarkdown)
  const played = new Set(c.instruments as Instrument[])
  let choices = chooseColumns(rows, played, headerRow)
  for (const change of c.changes ?? []) {
    if ('columnNames' in change) headerRow = changeHeaderRow(rows, isMarkdown, change.columnNames)
    else choices = changeColumnTarget(choices, change.column, change.target as ColumnTarget)
  }
  return {
    headerRow,
    targets: choices.map(({ target }) => target),
    tunes: tunesFromTable(rows, choices, headerRow, {
      played,
      date1904: c.date1904 ?? false,
    }).map(withoutSource),
    ...(markdown && { otherTunes: markdown.otherTunes.map(withoutSource) }),
  }
}

describe('a table', () => {
  // The Swift client reads the same file, so both clients read every table the same way.
  test.each(cases as ColumnsCase[])('$name', async (c) => {
    const { otherTunes } = c.expected
    expect(await readCase(c)).toEqual({
      ...c.expected,
      tunes: c.expected.tunes.map(foundTuneFrom),
      ...(otherTunes && { otherTunes: otherTunes.map(foundTuneFrom) }),
    })
  })
})
