import { INSTRUMENTS, type Instrument } from '../../../api/vocabulary'
import { COLUMN_TARGET_LABELS, fullTuningLabel } from '../importCopy'

export type TuningTarget = `tuning:${Instrument}`

/** What a column holds, other than a tuning, or that it holds nothing to import. */
export type PlainTarget =
  | 'title'
  | 'alternate_titles'
  | 'status'
  | 'key'
  | 'modes'
  /** Tunings that each name their instrument, as an export of Crosstune writes them. */
  | 'tunings'
  | 'genre'
  | 'tune_type'
  | 'time_signature'
  | 'part_structure'
  | 'composer_names'
  | 'learned_from_names'
  | 'learned_on'
  | 'notes'
  | 'links'
  | 'dont_import'
  /** A tuning column whose instrument the person must choose. */
  | 'choose_instrument'

export type ColumnTarget = PlainTarget | TuningTarget

const TUNING_INSTRUMENTS: ReadonlyMap<ColumnTarget, Instrument> = new Map(
  INSTRUMENTS.map((instrument) => [tuningTarget(instrument), instrument]),
)

const SHARED_TARGETS: ReadonlySet<ColumnTarget> = new Set([
  'links',
  'tunings',
  'dont_import',
  'choose_instrument',
])

export function tuningTarget(instrument: Instrument): TuningTarget {
  return `tuning:${instrument}`
}

/** The instrument that a tuning column is for, or null for any other target. */
export function instrumentOfTarget(target: ColumnTarget): Instrument | null {
  return TUNING_INSTRUMENTS.get(target) ?? null
}

/** True for a target that several columns can have at once. */
export function isSharedTarget(target: ColumnTarget): boolean {
  return SHARED_TARGETS.has(target)
}

/** True when the column gives a value to its tunes. */
export function isImported(target: ColumnTarget): boolean {
  return target !== 'dont_import' && target !== 'choose_instrument'
}

/** The name of a target, in a column's menu and in front of a value that was not imported. */
export function targetLabel(target: ColumnTarget): string {
  const instrument = instrumentOfTarget(target)
  return instrument ? fullTuningLabel(instrument) : COLUMN_TARGET_LABELS[target as PlainTarget]
}
