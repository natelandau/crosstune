import { INSTRUMENTS, TUNE_LIMITS, type Instrument } from '../../../api/vocabulary'
import type { FoundTune } from '../foundTune'
import { fullTuningLabel, notImportedValue, TUNING_LABEL } from '../importCopy'
import { isTooLong } from '../list/characters'
import { isSameTuning, tuningOfInstrument } from '../list/tunings'
import { isEmptyValue, type ReviewRow } from './reviewModel'

/** The instrument that the tunings are for, or `none` to import no tuning. */
export type TuningAnswer = Instrument | 'none'

/** The answers that replace an instrument chosen with no question, by that instrument. */
export type ChangedInstruments = ReadonlyMap<Instrument, TuningAnswer>

/** The tunings that went to an instrument with no question. */
export interface AssumedTunings {
  instrument: Instrument
  /** Each different tuning, as the app writes it for the instrument. */
  tunings: string[]
  /** How many rows have one of them. */
  rowCount: number
}

export interface SettledTunings<Row extends ReviewRow> {
  /** The rows, where a tuning that waits for an answer is still in `looseTuning`. */
  rows: Row[]
  /**
   * The instruments chosen with no question because no instrument is played and only one has the
   * tuning. More than one when the list has tunings of several such instruments.
   */
  assumed: Instrument[]
  /** What each instrument of `assumed` got, also when `changed` gave it to another. */
  assumedTunings: AssumedTunings[]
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
      isSame ? null : notImportedValue(fullTuningLabel(instrument), looseTuning),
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

const NO_ROWS: Omit<AssumedTunings, 'instrument'> = { tunings: [], rowCount: 0 }

/**
 * Give each tuning that names no instrument to the one it must be for, and find what to ask
 * about the others. Settle the `rowsToWrite` of `reviewSameNames`, so a merged row's
 * tuning counts. An unchecked row is settled too, but never causes a question. `changed` holds
 * the person's changes to the instruments chosen with no question.
 */
export function settleTunings<Row extends ReviewRow>(
  rows: readonly Row[],
  played: ReadonlySet<Instrument>,
  changed: ChangedInstruments = new Map(),
): SettledTunings<Row> {
  const assumed = new Map<Instrument, AssumedTunings>()
  const ask = new Set<Instrument>()
  const waiting: string[] = []

  const settled = changeLooseTunings(rows, (row, looseTuning) => {
    const having = INSTRUMENTS.filter((instrument) => tuningOfInstrument(looseTuning, instrument))
    const [only, second] = played.size === 0 ? having : having.filter((one) => played.has(one))
    if (only && !second) {
      if (played.size > 0) return placeTuning(row, looseTuning, only)
      if (row.included) {
        const { tunings, rowCount } = assumed.get(only) ?? NO_ROWS
        const tuning = tuningOfInstrument(looseTuning, only) ?? looseTuning
        assumed.set(only, {
          instrument: only,
          tunings: tunings.includes(tuning) ? tunings : [...tunings, tuning],
          rowCount: rowCount + 1,
        })
      }
      return applyAnswer(row, looseTuning, changed.get(only) ?? only)
    }
    if (row.included) {
      waiting.push(row.key)
      for (const instrument of having) ask.add(instrument)
    }
    return row
  })

  const assumedTunings = INSTRUMENTS.flatMap((instrument) => assumed.get(instrument) ?? [])
  return {
    rows: settled,
    assumed: assumedTunings.map(({ instrument }) => instrument),
    assumedTunings,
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
  return changeLooseTunings(rows, (row, looseTuning) => applyAnswer(row, looseTuning, answer))
}

function applyAnswer<Row extends ReviewRow>(
  row: Row,
  looseTuning: string,
  answer: TuningAnswer,
): Row {
  return answer === 'none' ? withoutLooseTuning(row, null) : placeTuning(row, looseTuning, answer)
}

/** The tunings that wait for an answer, as each instrument of `ask` would have them. */
export interface TuningChoices {
  choices: Pick<AssumedTunings, 'instrument' | 'tunings'>[]
  /** True when there are several choices and each one has every tuning. */
  isAnyPossible: boolean
}

/** Find what to show about the tunings that wait. */
export function tuningChoices(settled: SettledTunings<ReviewRow>): TuningChoices {
  const waiting = new Set(settled.waiting)
  const looseTunings = new Set(
    settled.rows.flatMap(({ key, tune }) =>
      waiting.has(key) && tune.looseTuning ? tune.looseTuning.trim() : [],
    ),
  )
  let isAnyPossible = settled.ask.length > 1
  const choices = settled.ask.map((instrument) => {
    const tunings = new Set<string>()
    for (const looseTuning of looseTunings) {
      const tuning = tuningOfInstrument(looseTuning, instrument)
      if (tuning) tunings.add(tuning)
      else isAnyPossible = false
    }
    return { instrument, tunings: [...tunings] }
  })
  return { choices, isAnyPossible }
}

/** What decides where a tuning that names no instrument goes. */
export interface TuningAnswers {
  played: ReadonlySet<Instrument>
  changedInstruments: ChangedInstruments
  tuningAnswer: TuningAnswer | null
}

/** A tune with its loose tuning where the answers put it. */
export interface AnsweredTuning {
  tune: FoundTune
  /** Where the tuning went by an answer or an assumption, null when neither placed it. */
  given: TuningAnswer | null
  /** True while the tuning needs an answer, and is still in `looseTuning`. */
  isWaiting: boolean
}

/**
 * Settle the tuning of one row alone, to show or edit the row's own values. The settled rows of
 * a review also hold what merged into each row. An unchecked row is settled as if it were checked.
 */
export function answeredTuning(
  tune: FoundTune,
  { played, changedInstruments, tuningAnswer }: TuningAnswers,
): AnsweredTuning {
  const row: ReviewRow = { key: '', tune, included: true, shortened: false }
  const { rows, assumed, waiting } = settleTunings([row], played, changedInstruments)
  const [only] = assumed
  if (waiting.length === 0) {
    const given = only ? (changedInstruments.get(only) ?? only) : null
    return { tune: rows[0]?.tune ?? tune, given, isWaiting: false }
  }
  if (tuningAnswer === null) return { tune, given: null, isWaiting: true }
  const [answered] = answerTunings(rows, tuningAnswer)
  return { tune: answered?.tune ?? tune, given: tuningAnswer, isWaiting: false }
}

/**
 * The changes that give a tune another tuning or capo on one instrument, where null clears it.
 * They hold all that `tune` says about tunings, so a tuning that an answer placed stays where it
 * went, and one that was left out keeps its note.
 */
export function tuningChanges(
  { tunings, capos, looseTuning, notImported }: FoundTune,
  instrument: Instrument,
  { tuning, capo }: { tuning?: string | null; capo?: number | null },
): Pick<FoundTune, 'tunings' | 'capos' | 'looseTuning' | 'notImported'> {
  return {
    tunings: tuning === undefined ? tunings : withValue(tunings, instrument, tuning),
    capos: capo === undefined ? capos : withValue(capos, instrument, capo),
    looseTuning,
    notImported,
  }
}

/** The values with one instrument's set, or left out when it has none. */
function withValue<Value>(
  values: Partial<Record<Instrument, Value>>,
  instrument: Instrument,
  value: Value | null,
): Partial<Record<Instrument, Value>> {
  const next: Partial<Record<Instrument, Value>> = {}
  for (const one of INSTRUMENTS) {
    const held = one === instrument ? value : values[one]
    if (held !== null && held !== undefined) next[one] = held
  }
  return next
}
