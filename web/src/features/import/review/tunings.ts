import { INSTRUMENTS, type Instrument } from '../../../api/vocabulary'
import { INSTRUMENT_LABELS } from '../../../constants'
import { tuningOfInstrument } from '../list/tunings'
import { isEmptyValue, type ReviewRow } from './reviewModel'

/** The instrument that the tunings are for, or `none` to import no tuning. */
export type TuningAnswer = Instrument | 'none'

export interface SettledTunings {
  /** The rows, where a tuning that waits for an answer is still in `looseTuning`. */
  rows: ReviewRow[]
  /**
   * The instruments chosen with no question because no instrument is played and only one has the
   * tuning. More than one when the list has tunings of several such instruments.
   */
  assumed: Instrument[]
  /** The instruments that have a tuning that waits. Empty when there is nothing to ask. */
  ask: Instrument[]
}

function withoutLooseTuning(row: ReviewRow, note: string | null): ReviewRow {
  const { tune } = row
  const notImported = note === null ? tune.notImported : [...tune.notImported, note]
  return { ...row, tune: { ...tune, looseTuning: null, notImported } }
}

/** Give the row's tuning to the instrument, or note it when the instrument cannot hold it. */
function placeTuning(row: ReviewRow, looseTuning: string, instrument: Instrument): ReviewRow {
  const { tune } = row
  const tuning = tuningOfInstrument(looseTuning, instrument)
  if (tuning === null || !isEmptyValue(tune.tunings[instrument])) {
    return withoutLooseTuning(row, `${INSTRUMENT_LABELS[instrument]} Tuning ${looseTuning}`)
  }
  return {
    ...row,
    tune: { ...tune, tunings: { ...tune.tunings, [instrument]: tuning }, looseTuning: null },
  }
}

function changeLooseTunings(
  rows: readonly ReviewRow[],
  change: (row: ReviewRow, looseTuning: string) => ReviewRow,
): ReviewRow[] {
  return rows.map((row) => {
    const { looseTuning } = row.tune
    return looseTuning === null || isEmptyValue(looseTuning) ? row : change(row, looseTuning)
  })
}

/**
 * Give each tuning that names no instrument to the one it must be for, and find what to ask
 * about the others. Settle the rows that `rowsAfterMerges` gives, so a merged row's tuning
 * counts. An unchecked row is settled too, but never causes a question.
 */
export function settleTunings(
  rows: readonly ReviewRow[],
  played: ReadonlySet<Instrument>,
): SettledTunings {
  const assumed = new Set<Instrument>()
  const ask = new Set<Instrument>()

  const settled = changeLooseTunings(rows, (row, looseTuning) => {
    const having = INSTRUMENTS.filter((instrument) => tuningOfInstrument(looseTuning, instrument))
    // No answer could place it, so asking would not help.
    if (having.length === 0) return withoutLooseTuning(row, `Tuning ${looseTuning}`)

    const [only, second] = played.size === 0 ? having : having.filter((one) => played.has(one))
    if (only && !second) {
      if (played.size === 0 && row.included) assumed.add(only)
      return placeTuning(row, looseTuning, only)
    }
    if (row.included) for (const instrument of having) ask.add(instrument)
    return row
  })

  return {
    rows: settled,
    assumed: INSTRUMENTS.filter((instrument) => assumed.has(instrument)),
    ask: INSTRUMENTS.filter((instrument) => ask.has(instrument)),
  }
}

/**
 * Apply the person's answer to every tuning that still names no instrument. Give it the settled
 * rows to answer the question, or the rows from before `settleTunings` to change an assumed
 * instrument. A tuning that the instrument does not have is noted as not imported.
 */
export function answerTunings(rows: readonly ReviewRow[], answer: TuningAnswer): ReviewRow[] {
  return changeLooseTunings(rows, (row, looseTuning) =>
    answer === 'none' ? withoutLooseTuning(row, null) : placeTuning(row, looseTuning, answer),
  )
}
