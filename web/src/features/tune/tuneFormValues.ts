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
import { storedDay, storedText } from '../../ui/form/calendarDay'
import {
  setTuning,
  tuningEntry,
  tuningsMap,
  type TuningPatch,
  type TuningsMap,
} from '../../domain/instruments'
import { timeSignatureFor } from './tuneTypes'
import { blankToNull } from '../../text/blank'
import { tidyNames } from '../../text/names'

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
  composer_names: string[]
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
  learned_from_names: string[]
  learned_on: string
  notes: string
}

export function emptyValues(): TuneFormValues {
  return {
    title: '',
    alternate_titles: '',
    key: '',
    modes: [],
    composer_names: [],
    tunings: {},
    genre: '',
    tune_type: '',
    part_structure: '',
    time_signature: '4/4',
    unknown_time_signature: null,
    is_crooked: false,
    lyrics: '',
    status: 'want_to_learn',
    learned_from_names: [],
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

/** A tuning and capo, either of which may be unset, as the form holds them. */
export const tuningValuesFrom = ({
  tuning,
  capo,
}: {
  tuning: string | null
  capo: number | null
}): TuningValues => ({ tuning: tuning ?? '', capo: capo === null ? '' : String(capo) })

/** The change to store for the parts `values` names. */
export function tuningPatchOf({ tuning, capo }: Partial<TuningValues>): TuningPatch {
  return {
    ...(tuning !== undefined && { tuning: blankToNull(tuning) }),
    ...(capo !== undefined && { capo: capo === '' ? null : Number(capo) }),
  }
}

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
    composer_names: [...tune.composer_names],
    tunings: Object.fromEntries(
      INSTRUMENTS.map((instrument) => {
        return [instrument, tuningValuesFrom(tuningEntry(tune.tunings, instrument))]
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
    learned_from_names: [...userTune.learned_from_names],
    learned_on: userTune.learned_on ?? '',
    notes: userTune.notes ?? '',
  }
}

/**
 * The modes a save writes: the form's modes, in order, in the stored places that hold a mode this
 * client knows, then any the form adds. A stored mode this client does not know, which the form
 * cannot show, keeps its place.
 */
function modesFromValues(values: TuneFormValues, stored: readonly string[] = []): string[] {
  const shown = values.modes.filter((m): m is Mode => m !== '')
  let next = 0
  const kept = stored.flatMap((mode) => {
    if (asMode(mode) === '') return [mode]
    return next < shown.length ? [shown[next++]!] : []
  })
  // The form offers no part past the limit, the stored unknown modes counted, so this only guards.
  return [...kept, ...shown.slice(next)].slice(0, TUNE_LIMITS.modes)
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
    const { tuning = null, capo = null } = tuningPatchOf(entry)
    const current = tuningEntry(stored, instrument)
    if (tuning === current.tuning && capo === current.capo) continue
    tunings = setTuning(tunings, instrument, { tuning, capo })
  }
  return tunings
}

/**
 * The inputs a save writes. Pass the stored tune when editing one, so the save keeps the tuning
 * fields this client does not know, which the form cannot show.
 */
export function inputsFromValues(
  values: TuneFormValues,
  stored?: { tune: LocalTune },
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
      modes: modesFromValues(values, stored?.tune.modes),
      composer_names: tidyNames(values.composer_names),
      tunings: tuningsFromValues(values, stored?.tune.tunings),
      genre: blankToNull(values.genre),
      tune_type: blankToNull(values.tune_type),
      part_structure: blankToNull(values.part_structure),
      time_signature: values.time_signature || values.unknown_time_signature,
      is_crooked: values.is_crooked,
      lyrics: blankToNull(values.lyrics),
    },
    userTune: {
      status: values.status,
      learned_from_names: tidyNames(values.learned_from_names),
      learned_on: learnedOnDate(values.learned_on),
      notes: blankToNull(values.notes),
    },
  }
}

/** The form's mode rows: one per part, and one empty row for a tune with no mode. */
export const modeRows = (modes: readonly (Mode | '')[]): (Mode | '')[] =>
  modes.length === 0 ? [''] : [...modes]

/** The stored modes this client does not know, which a save keeps and the form cannot show. */
export const unknownModeCount = (tune: LocalTune): number =>
  tune.modes.filter((mode) => asMode(mode) === '').length

/**
 * Whether a row for another part's mode may be added: one is left, with `unknownModes` stored
 * modes this client does not know taking places too, and the last is set.
 */
export function canAddPartMode(modes: readonly (Mode | '')[], unknownModes = 0): boolean {
  const rows = modeRows(modes)
  return rows.length + unknownModes < TUNE_LIMITS.modes && rows.at(-1) !== ''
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

/** The date to store, or null for none or for text that is not a whole `YYYY-MM-DD` day. */
export function learnedOnDate(text: string): string | null {
  const day = storedDay(text)
  return day && storedText(day)
}
