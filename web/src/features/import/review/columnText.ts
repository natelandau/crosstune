import { INSTRUMENTS, type Instrument } from '../../../api/vocabulary'
import { tuningDisplay } from '../../../domain/instruments'
import { formatLearnedOn } from '../../tune/attributeRows'
import type { FoundTune } from '../foundTune'
import { cellAt, type TableRow } from '../table/cells'
import { readDayCount } from '../table/dates'
import { instrumentOfTarget, tuningTarget, type ColumnTarget } from '../table/targets'
import { tuningsMapOf } from './planImport'

const ALL_INSTRUMENTS: ReadonlySet<Instrument> = new Set(INSTRUMENTS)

/**
 * What to show for a value of a column that holds `target`. A spreadsheet stores a date as a count
 * of days, which reads as the app shows dates. Any other value stays as it was written.
 */
export function shownValue(text: string, target: ColumnTarget, date1904: boolean): string {
  const date = target === 'learned_on' ? readDayCount(text, date1904) : null
  return date ? formatLearnedOn(date) : text
}

/** What a cell shows under a column, with its addresses only when it holds no text. */
export function cellText(
  target: ColumnTarget,
  row: TableRow,
  column: number,
  date1904: boolean,
): string {
  const { text, urls } = cellAt(row, column)
  return shownValue(text || urls.join(' '), target, date1904)
}

/**
 * What a tune's row shows under a column that holds `target`: the tune's own value where the
 * person can change it elsewhere on the row, else what the table's cell says.
 */
export function columnText(
  target: ColumnTarget,
  tune: FoundTune,
  row: TableRow | undefined,
  column: number,
  date1904: boolean,
): string {
  const instrument = instrumentOfTarget(target)
  if (instrument) return tuningDisplay(instrument, tuningsMapOf(tune)) ?? ''
  switch (target) {
    case 'tunings': {
      const tunings = tuningsMapOf(tune)
      return INSTRUMENTS.flatMap(
        (one) => tuningDisplay(one, tunings, { namedFor: ALL_INSTRUMENTS }) ?? [],
      ).join(', ')
    }
    case 'modes':
      return tune.modes.join(', ')
    case 'genre':
      return tune.genre ?? ''
    case 'tune_type':
      return tune.tuneType ?? ''
    case 'learned_from_names':
      return tune.learnedFromNames.join(', ')
    default:
      return row ? cellText(target, row, column, date1904) : ''
  }
}

/** The tune without the values that its row shows under a column, for the line below them. */
export function withoutColumnValues(
  tune: FoundTune,
  targets: ReadonlySet<ColumnTarget>,
): FoundTune {
  const others = targets.has('tunings')
    ? []
    : INSTRUMENTS.filter((instrument) => !targets.has(tuningTarget(instrument)))
  const keepOthers = <T>(values: Partial<Record<Instrument, T>>): Partial<Record<Instrument, T>> =>
    Object.fromEntries(
      others.flatMap((instrument) =>
        values[instrument] === undefined ? [] : [[instrument, values[instrument]]],
      ),
    )
  return {
    ...tune,
    key: targets.has('key') ? null : tune.key,
    // The key's own column shows the mode beside the key.
    modes: targets.has('key') || targets.has('modes') ? [] : tune.modes,
    status: targets.has('status') ? null : tune.status,
    tunings: keepOthers(tune.tunings),
    capos: keepOthers(tune.capos),
    learnedFromNames: targets.has('learned_from_names') ? [] : tune.learnedFromNames,
  }
}
