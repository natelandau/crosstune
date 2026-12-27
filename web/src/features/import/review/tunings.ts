import { INSTRUMENTS, TUNE_LIMITS, type Instrument } from '../../../api/vocabulary'
import { notImportedValue, TUNING_LABEL, tuningLabel } from '../importCopy'
import { isTooLong } from '../list/characters'
import { isSameTuning, tuningOfInstrument } from '../list/tunings'
import { isEmptyValue, type ReviewRow } from './reviewModel'

/** The instrument that the tunings are for, or `none` to import no tuning. */
export type TuningAnswer = Instrument | 'none'

export interface SettledTunings<Row extends ReviewRow> {
  /** The rows, where a tuning that waits for an answer is still in `looseTuning`. */
  rows: Row[]
  /**
   * The instruments chosen with no question because no instrument is played and only one has the
   * tuning. More than one when the list has tunings of several such instruments.
   */
  assumed: Instrument[]
  /** The keys of the checked rows whose tuning waits for the person's answer. */
  waiting: string[]
  /**
   * The instruments that have at least one of the tunings that wait. It can be empty while
   * tunings wait, because the app suggests no instrument for some.
   */
  ask: Instrument[]
}

function withoutLooseTuning<Row extends ReviewRow>(row: Row, note: string | null): Row {
  const { tune } = row
  const notImported = note === null ? tune.notImported : [...tune.notImported, note]
  return { ...row, tune: { ...tune, looseTuning: null, notImported } }
}

/**
 * Give the row's tuning to the instrument, as written when the app does not suggest it. A
 * tuning that the instrument has already stays, and a different one is noted.
 */
function placeTuning<Row extends ReviewRow>(
  row: Row,
  looseTuning: string,
  instrument: Instrument,
): Row {
  const { tune } = row
  const filled = tune.tunings[instrument]
  if (filled !== undefined && !isEmptyValue(filled)) {
    const isSame = isSameTuning(filled, looseTuning, instrument)
    return withoutLooseTuning(
      row,
      isSame ? null : notImportedValue(tuningLabel(instrument), looseTuning),
    )
  }
  const tuning = tuningOfInstrument(looseTuning, instrument) ?? looseTuning
  return {
    ...row,
    tune: { ...tune, tunings: { ...tune.tunings, [instrument]: tuning }, looseTuning: null },
  }
}

/** Change each row with a loose tuning, and note a text that is too long for any instrument. */
function changeLooseTunings<Row extends ReviewRow>(
  rows: readonly Row[],
  change: (row: Row, looseTuning: string) => Row,
): Row[] {
  return rows.map((row) => {
    const looseTuning = row.tune.looseTuning?.trim() ?? ''
    if (looseTuning === '') return row
    return isTooLong(looseTuning, TUNE_LIMITS.tuning)
      ? withoutLooseTuning(row, notImportedValue(TUNING_LABEL, looseTuning))
      : change(row, looseTuning)
  })
}

/**
 * Give each tuning that names no instrument to the one it must be for, and find what to ask
 * about the others. Settle the `rowsToWrite` of `reviewSameNames`, so a merged row's
 * tuning counts. An unchecked row is settled too, but never causes a question.
 */
export function settleTunings<Row extends ReviewRow>(
  rows: readonly Row[],
  played: ReadonlySet<Instrument>,
): SettledTunings<Row> {
  const assumed = new Set<Instrument>()
  const ask = new Set<Instrument>()
  const waiting: string[] = []

  const settled = changeLooseTunings(rows, (row, looseTuning) => {
    const having = INSTRUMENTS.filter((instrument) => tuningOfInstrument(looseTuning, instrument))
    const [only, second] = played.size === 0 ? having : having.filter((one) => played.has(one))
    if (only && !second) {
      if (played.size === 0 && row.included) assumed.add(only)
      return placeTuning(row, looseTuning, only)
    }
    if (row.included) {
      waiting.push(row.key)
      for (const instrument of having) ask.add(instrument)
    }
    return row
  })

  return {
    rows: settled,
    assumed: INSTRUMENTS.filter((instrument) => assumed.has(instrument)),
    waiting,
    ask: INSTRUMENTS.filter((instrument) => ask.has(instrument)),
  }
}

/**
 * Apply the person's answer to every tuning that still names no instrument. Give it the settled
 * rows to answer the question, or the rows from before `settleTunings` to change an assumed
 * instrument. The instrument also takes a tuning that the app does not suggest for it, because
 * musicians use more tunings than those.
 */
export function answerTunings<Row extends ReviewRow>(
  rows: readonly Row[],
  answer: TuningAnswer,
): Row[] {
  return changeLooseTunings(rows, (row, looseTuning) =>
    answer === 'none' ? withoutLooseTuning(row, null) : placeTuning(row, looseTuning, answer),
  )
}
