import { useMemo } from 'react'
import type { Instrument } from '../../api/vocabulary'
import {
  allUseTunings,
  columnButtonName,
  repeatedColumnName,
  TUNING_HAS_NO_INSTRUMENT,
  unnamedColumn,
} from './importCopy'
import type { ColumnChoices, FoundTable } from './importPages'
import { shownValue } from './review/columnText'
import type { TableRow } from './table/cells'
import type { ColumnChoice } from './table/columns'
import { columnTexts, haveSameTunings, summarizeTable } from './table/summary'
import { targetLabel } from './table/targets'

/** What the person sees of one column and its choice, on every layout. */
export interface ShownColumn {
  /** The column's own name, or its place when it has none. */
  name: string
  /** Names the button that changes the choice, unlike that of any other column. */
  buttonName: string
  /** Its first values, each cut to a short text. */
  samples: string[]
  choice: ColumnChoice
  /** Why the person must choose, or null for a column that does not wait. */
  reason: string | null
  /** True when its values can be tunings that each name their instrument. */
  offersNamedTunings: boolean
}

/** Read what a page shows of a table's columns. `rows` are the rows that can give a tune. */
export function useShownColumns(
  table: FoundTable,
  { columns, headerRow, namedTuningColumns, played }: ColumnChoices,
): { columns: ShownColumn[]; rows: readonly TableRow[] } {
  const count = columns.length
  const summary = useMemo(
    () => summarizeTable(table.rows, headerRow, count),
    [table, headerRow, count],
  )
  const shown = useMemo(() => {
    const names = summary.columns.map(({ name }, index) => name || unnamedColumn(index + 1))
    return columns.map((choice, index): ShownColumn => {
      const { target } = choice
      const name = names[index] ?? unnamedColumn(index + 1)
      const isRepeated = names.indexOf(name) !== names.lastIndexOf(name)
      const { samples = [], hasNamedTunings = false } = summary.columns[index] ?? {}
      return {
        name,
        buttonName: columnButtonName(
          isRepeated ? repeatedColumnName(name, index + 1) : name,
          targetLabel(target),
        ),
        samples: samples.map((text) => shownValue(text, target, table.date1904)),
        choice,
        reason:
          target === 'choose_instrument'
            ? reasonToChoose(columnTexts(summary.rows, index), choice, played)
            : null,
        offersNamedTunings:
          hasNamedTunings || namedTuningColumns.has(index) || target === 'tunings',
      }
    })
  }, [table, summary, columns, namedTuningColumns, played])
  return { columns: shown, rows: summary.rows }
}

function reasonToChoose(
  tunings: readonly string[],
  { fittingInstruments }: ColumnChoice,
  played: ReadonlySet<Instrument>,
): string {
  return haveSameTunings(tunings, fittingInstruments)
    ? allUseTunings(fittingInstruments, played)
    : TUNING_HAS_NO_INSTRUMENT
}
