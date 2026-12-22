import { INSTRUMENTS, type Instrument } from '../api/vocabulary'
import { BANJO_NAME, CAPO_INSTRUMENTS, INSTRUMENT_LABELS, STANDARD_TUNINGS } from '../constants'
import { isInstrument, storedInstruments, type LocalUserSettings } from '../db/types'
import { completeRecord } from './completeRecord'

/** The footer under the instruments setting, wherever it is asked. */
export const INSTRUMENTS_HELP = 'Tunes show a tuning for each instrument chosen here.'

export function instrumentsFrom(
  row: LocalUserSettings | null | undefined,
): ReadonlySet<Instrument> {
  const stored = storedInstruments(row)
  return new Set((stored ?? []).filter(isInstrument))
}

/** One instrument's entry in a tune's tunings. A field is present only when it is set. */
export interface TuningEntry {
  tuning?: string
  capo?: number
}

/**
 * The tunings of a tune or a recording. A key can name an instrument this client does not know
 * yet, and a value can take a shape it does not know, so entries are read through `tuningEntry`.
 */
export type TuningsMap = Record<string, unknown>

/** A filter or bulk edit field that reads one instrument's tuning out of the map. */
export type TuningKey = `tuning:${Instrument}`

export const tuningKey = (instrument: Instrument): TuningKey => `tuning:${instrument}`

export const TUNING_KEYS: readonly TuningKey[] = INSTRUMENTS.map(tuningKey)

const KEY_INSTRUMENTS = new Map<string, Instrument>(
  INSTRUMENTS.map((instrument) => [tuningKey(instrument), instrument]),
)

export function isTuningKey(key: string): key is TuningKey {
  return KEY_INSTRUMENTS.has(key)
}

export function tuningKeyInstrument(key: TuningKey): Instrument
export function tuningKeyInstrument(key: string): Instrument | undefined
export function tuningKeyInstrument(key: string): Instrument | undefined {
  return KEY_INSTRUMENTS.get(key)
}

/** The tuning a filter's key reads out of the map, or null when none is set. */
export function tuningForKey(tunings: unknown, key: TuningKey): string | null {
  return tuningEntry(tunings, KEY_INSTRUMENTS.get(key)!).tuning
}

/** One value per tuning key, typed as a complete record. */
export function byTuningKey<T>(value: (instrument: Instrument) => T): Record<TuningKey, T> {
  return completeRecord(
    TUNING_KEYS,
    INSTRUMENTS.map((instrument) => [tuningKey(instrument), value(instrument)] as const),
  )
}

const OTHER_BANJO: Partial<Record<Instrument, Instrument>> = {
  five_string_banjo: 'tenor_banjo',
  tenor_banjo: 'five_string_banjo',
}

/**
 * An instrument's name everywhere but Settings, where the musician picks between the full names.
 * A player of one kind of banjo calls it a banjo. The kind they do not play keeps its full name,
 * so a tune that holds a tuning for each still tells them apart.
 */
export function instrumentName(instrument: Instrument, played: ReadonlySet<Instrument>): string {
  const otherBanjo = OTHER_BANJO[instrument]
  return otherBanjo && played.has(instrument) && !played.has(otherBanjo)
    ? BANJO_NAME
    : INSTRUMENT_LABELS[instrument]
}

export const tuningLabel = (instrument: Instrument, played: ReadonlySet<Instrument>) =>
  `${instrumentName(instrument, played)} Tuning`

export const capoLabel = (instrument: Instrument, played: ReadonlySet<Instrument>) =>
  `${instrumentName(instrument, played)} Capo`

interface DisplayOptions {
  /** The instruments the musician plays, to start the text with the instrument's name for them. */
  namedFor?: ReadonlySet<Instrument>
}

// A pulled row can come from a server newer than this client, so the map is read defensively
// and written back with every key it arrived with.
export function tuningsMap(tunings: unknown): TuningsMap {
  return isRecord(tunings) ? { ...tunings } : {}
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

export function tuningEntry(
  tunings: unknown,
  instrument: Instrument,
): { tuning: string | null; capo: number | null } {
  const entry = tuningsMap(tunings)[instrument]
  if (!isRecord(entry)) return { tuning: null, capo: null }
  const { tuning, capo } = entry
  return {
    tuning: typeof tuning === 'string' ? tuning : null,
    capo: typeof capo === 'number' ? capo : null,
  }
}

/** A change to one instrument's entry: a part left out is kept, and null clears it. */
export interface TuningPatch {
  tuning?: string | null
  capo?: number | null
}

/** The map with one instrument's entry changed and every other key kept. Never mutates. */
export function setTuning(
  tunings: unknown,
  instrument: Instrument,
  patch: TuningPatch,
): TuningsMap {
  const current = tuningEntry(tunings, instrument)
  const tuning = patch.tuning === undefined ? current.tuning : patch.tuning
  const capo = patch.capo === undefined ? current.capo : patch.capo
  // Written the way the API stores it: no null fields, and no capo key at all on an instrument
  // without one, which InstrumentTuning refuses whatever its value.
  const entry: TuningEntry = {}
  if (tuning !== null) entry.tuning = tuning
  if (capo !== null && CAPO_INSTRUMENTS[instrument]) entry.capo = capo
  const next = tuningsMap(tunings)
  if (Object.keys(entry).length === 0) delete next[instrument]
  else next[instrument] = entry
  return next
}

/**
 * The map `setTuning` gives, or null when the change leaves the instrument's tuning and capo as
 * they are, so a pick of the stored value writes nothing.
 */
export function changedTunings(
  tunings: unknown,
  instrument: Instrument,
  patch: TuningPatch,
): TuningsMap | null {
  const next = setTuning(tunings, instrument, patch)
  const before = tuningEntry(tunings, instrument)
  const after = tuningEntry(next, instrument)
  return before.tuning === after.tuning && before.capo === after.capo ? null : next
}

/** Instruments to show a tuning for: every played one, plus any the tune already holds. */
export function tuningInstruments(
  instruments: ReadonlySet<Instrument>,
  tune: { tunings?: unknown } | null,
): Instrument[] {
  return INSTRUMENTS.filter((instrument) => {
    if (instruments.has(instrument)) return true
    const { tuning, capo } = tuningEntry(tune?.tunings, instrument)
    return tuning !== null || capo !== null
  })
}

const labeledText = (label: string, text: string) => `${label}: ${text}`

/** A tuning's text prefixed with its instrument's name, as `Mandolin: GDAE`. */
export function withInstrumentLabel(
  instrument: Instrument,
  text: string,
  played: ReadonlySet<Instrument>,
): string {
  return labeledText(instrumentName(instrument, played), text)
}

/**
 * One tuning's text: the tuning, its capo, or both. `options.namedFor` starts it with the
 * instrument's name.
 */
export function tuningDisplay(
  instrument: Instrument,
  tunings: unknown,
  options?: DisplayOptions,
): string | null {
  const { tuning, capo } = tuningEntry(tunings, instrument)
  const text = capo === null ? tuning : tuning === null ? `Capo ${capo}` : `${tuning}, capo ${capo}`
  if (text === null) return null
  return options?.namedFor ? withInstrumentLabel(instrument, text, options.namedFor) : text
}

/**
 * One tuning's text as `tuningDisplay` gives it, or null for the instrument's standard tuning
 * with no capo.
 */
export function tuningSummary(instrument: Instrument, tunings: unknown): string | null {
  const { tuning, capo } = tuningEntry(tunings, instrument)
  if (capo === null && tuning !== null && tuning === STANDARD_TUNINGS[instrument]) return null
  return tuningDisplay(instrument, tunings)
}

/** One instrument's tuning text, and the instrument's label where the text needs one. */
export interface TuningPart {
  label: string | null
  text: string
}

/** A tuning part as one string, as `Mandolin: GDAE`. */
export const tuningPartText = ({ label, text }: TuningPart): string =>
  label === null ? text : labeledText(label, text)

/**
 * Each played instrument's tuning or capo, in instrument order. A player of one instrument knows
 * whose tuning it is; two instruments can share a name, so several are named. `withStandard`
 * keeps a standard tuning, for a list where no text means the tuning is not known.
 */
export function playedTuningParts(
  tunings: unknown,
  instruments: ReadonlySet<Instrument>,
  { withStandard }: { withStandard: boolean },
): TuningPart[] {
  const describe = withStandard ? tuningDisplay : tuningSummary
  return INSTRUMENTS.filter((instrument) => instruments.has(instrument)).flatMap((instrument) => {
    const text = describe(instrument, tunings)
    if (!text) return []
    return [{ label: instruments.size > 1 ? instrumentName(instrument, instruments) : null, text }]
  })
}

/** A tune row's tunings as one line, with standard tunings left unsaid. */
export function playedTunings(tunings: unknown, instruments: ReadonlySet<Instrument>): string {
  return playedTuningParts(tunings, instruments, { withStandard: false })
    .map(tuningPartText)
    .join(' · ')
}
