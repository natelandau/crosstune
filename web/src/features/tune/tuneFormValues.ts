import {
  INSTRUMENTS,
  MODES,
  TUNE_LIMITS,
  TIME_SIGNATURES,
  type Instrument,
  type Mode,
  type TuneStatus,
  type TimeSignature,
} from '../../api/vocabulary'
import type { TuneInput, UserTuneInput } from '../../commands/tunes'
import type { LocalTune, LocalUserTune } from '../../db/types'
import { isTuneStatus } from '../../domain/status'
import { isFullYear, YEAR_FORMAT, type DateParts } from '../../ui/partialDate'
import { setTuning, tuningEntry, tuningsMap, type TuningsMap } from '../../domain/instruments'
import { timeSignatureFor } from './tuneTypes'
import { blankToNull } from '../../text/blank'

/** One instrument's tuning and capo as the form holds them: text, empty when unset. */
export interface TuningValues {
  tuning: string
  capo: string
}

export interface TuneFormValues {
  title: string
  alternate_titles: string
  key: string
  modes: (Mode | '')[]
  composer: string
  tunings: Partial<Record<Instrument, TuningValues>>
  genre: string
  tune_type: string
  part_structure: string
  time_signature: TimeSignature | ''
  /**
   * A stored time signature this client does not offer, which `time_signature` reads as empty,
   * or null. A save keeps it until a time signature is chosen or cleared.
   */
  unknown_time_signature: string | null
  is_crooked: boolean
  lyrics: string
  status: TuneStatus
  learned_from: string
  learned_on: string
  notes: string
}

export function emptyValues(): TuneFormValues {
  return {
    title: '',
    alternate_titles: '',
    key: '',
    modes: [],
    composer: '',
    tunings: {},
    genre: '',
    tune_type: '',
    part_structure: '',
    time_signature: '4/4',
    unknown_time_signature: null,
    is_crooked: false,
    lyrics: '',
    status: 'want_to_learn',
    learned_from: '',
    learned_on: '',
    notes: '',
  }
}

// A server row can carry a facet value from a schema version this client predates;
// fall back rather than trust it as one of this client's known options.
const asMode = (value: string | null | undefined): Mode | '' =>
  MODES.find((mode) => mode === value) ?? ''

export const asTimeSignature = (value: string | null | undefined): TimeSignature | '' =>
  TIME_SIGNATURES.find((signature) => signature === value) ?? ''

/** One instrument's tuning and capo, both empty when the form holds none. */
export const tuningValuesOf = (
  tunings: TuneFormValues['tunings'],
  instrument: Instrument,
): TuningValues => tunings[instrument] ?? { tuning: '', capo: '' }

export function valuesFromRows(tune: LocalTune, userTune: LocalUserTune): TuneFormValues {
  return {
    title: tune.title,
    alternate_titles: tune.alternate_titles.join(', '),
    key: tune.key ?? '',
    modes: tune.modes.map(asMode).filter((m): m is Mode => m !== ''),
    composer: tune.composer ?? '',
    tunings: Object.fromEntries(
      INSTRUMENTS.map((instrument) => {
        const { tuning, capo } = tuningEntry(tune.tunings, instrument)
        return [instrument, { tuning: tuning ?? '', capo: capo === null ? '' : String(capo) }]
      }),
    ),
    genre: tune.genre ?? '',
    tune_type: tune.tune_type ?? '',
    part_structure: tune.part_structure ?? '',
    time_signature: asTimeSignature(tune.time_signature),
    unknown_time_signature:
      tune.time_signature && !asTimeSignature(tune.time_signature) ? tune.time_signature : null,
    is_crooked: tune.is_crooked,
    lyrics: tune.lyrics ?? '',
    status: isTuneStatus(userTune.status) ? userTune.status : 'want_to_learn',
    learned_from: userTune.learned_from ?? '',
    learned_on: userTune.learned_on ?? '',
    notes: userTune.notes ?? '',
  }
}

/**
 * The stored map with each instrument the form changed written over it. A key this client does
 * not know, and every field of an entry the form left as stored, survives the save.
 */
function tuningsFromValues(values: TuneFormValues, stored: unknown): TuningsMap {
  let tunings = tuningsMap(stored)
  for (const instrument of INSTRUMENTS) {
    const entry = values.tunings[instrument]
    if (!entry) continue
    const tuning = blankToNull(entry.tuning)
    const capo = entry.capo === '' ? null : Number(entry.capo)
    const current = tuningEntry(stored, instrument)
    if (tuning === current.tuning && capo === current.capo) continue
    tunings = setTuning(tunings, instrument, { tuning, capo })
  }
  return tunings
}

export function inputsFromValues(
  values: TuneFormValues,
  stored?: unknown,
): {
  tune: TuneInput
  userTune: UserTuneInput
} {
  return {
    tune: {
      title: values.title.trim(),
      alternate_titles: values.alternate_titles
        .split(',')
        .map((t) => t.trim())
        .filter(Boolean)
        .slice(0, TUNE_LIMITS.alternate_titles_count),
      key: blankToNull(values.key),
      modes: values.modes.filter((m): m is Mode => m !== ''),
      composer: blankToNull(values.composer),
      tunings: tuningsFromValues(values, stored),
      genre: blankToNull(values.genre),
      tune_type: blankToNull(values.tune_type),
      part_structure: blankToNull(values.part_structure),
      time_signature: values.time_signature || values.unknown_time_signature,
      is_crooked: values.is_crooked,
      lyrics: blankToNull(values.lyrics),
    },
    userTune: {
      status: values.status,
      learned_from: blankToNull(values.learned_from),
      learned_on: learnedOnDate(values.learned_on),
      notes: blankToNull(values.notes),
    },
  }
}

/** The form's mode rows: one per part, and one empty row for a tune with no mode. */
export const modeRows = (modes: readonly (Mode | '')[]): (Mode | '')[] =>
  modes.length === 0 ? [''] : [...modes]

/** Whether a row for another part's mode may be added: one is left, and the last is set. */
export function canAddPartMode(modes: readonly (Mode | '')[]): boolean {
  const rows = modeRows(modes)
  return rows.length < TUNE_LIMITS.modes && rows.at(-1) !== ''
}

/**
 * The mode rows with one part's mode set, or emptied for a value this client does not know. A
 * part past the last row adds rows up to it.
 */
export function partModeChanged(
  modes: readonly (Mode | '')[],
  index: number,
  value: string,
): (Mode | '')[] {
  const rows = modeRows(modes)
  return Array.from({ length: Math.max(rows.length, index + 1) }, (_, i) =>
    i === index ? asMode(value) : (rows[i] ?? ''),
  )
}

/** The values after choosing a time signature, or clearing it with '', which also drops an unknown one. */
export const timeSignatureChanged = (
  values: TuneFormValues,
  timeSignature: TimeSignature | '',
): TuneFormValues => ({ ...values, time_signature: timeSignature, unknown_time_signature: null })

/** The values after choosing a type, whose time signature fills one the tune does not have. */
export function typeChanged(values: TuneFormValues, type: string): TuneFormValues {
  const next = { ...values, tune_type: type }
  const fill = timeSignatureFor(type)
  const hasNone = values.time_signature === '' && values.unknown_time_signature === null
  return fill && hasNone ? timeSignatureChanged(next, fill) : next
}

export const TITLE_REQUIRED = 'A title is required'

/** A learned-on date given only in part; the API stores a whole date and none is invented. */
export const LEARNED_ON_INCOMPLETE = 'Enter the year, month, and day.'

/**
 * The learned-on date as the form holds it: year, month, and day joined by hyphens, a full
 * date as stored or as much of one as the player has given so far. A month outlives a cleared
 * year, so retyping the year brings it back.
 */
export function learnedOnParts(text: string): DateParts {
  const [year = '', month = '', day = ''] = text.split('-')
  const part = (value: string) => (value === '' ? '' : String(Number(value)))
  return { year, month: part(month), day: part(day) }
}

export function learnedOnText({ year, month, day }: DateParts): string {
  const parts = [year, month, day]
  while (parts.length > 0 && parts.at(-1) === '') parts.pop()
  return parts.join('-')
}

/** The first part that keeps the learned-on date from being saved, or null when it can be. */
export function learnedOnRefusedPart(text: string): keyof DateParts | null {
  const { year, month, day } = learnedOnParts(text)
  if (text === '') return null
  if (!isFullYear(year)) return 'year'
  if (month === '') return 'month'
  if (day === '') return 'day'
  return null
}

/** Why the learned-on date cannot be saved, or null when it can: it is empty or whole. */
export function learnedOnError(text: string): string | null {
  const refused = learnedOnRefusedPart(text)
  if (refused === null) return null
  const { year } = learnedOnParts(text)
  return refused === 'year' && year !== '' ? YEAR_FORMAT : LEARNED_ON_INCOMPLETE
}

/** The date to store, or null for none. Only a whole date is saved, so this never fills a part. */
export function learnedOnDate(text: string): string | null {
  if (text === '' || learnedOnRefusedPart(text) !== null) return null
  const { year, month, day } = learnedOnParts(text)
  return `${year}-${month.padStart(2, '0')}-${day.padStart(2, '0')}`
}
