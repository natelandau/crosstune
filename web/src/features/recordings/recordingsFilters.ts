import type { Instrument } from '../../api/vocabulary'
import { ALL_KEYS } from '../../constants'
import { completeRecord } from '../../domain/completeRecord'
import {
  byTuningKey,
  isTuningKey,
  TUNING_KEYS,
  tuningForKey,
  tuningKey,
  tuningKeyInstrument,
  tuningLabel,
  withInstrumentLabel,
  type TuningKey,
} from '../../domain/instruments'
import { compareNames } from '../../text/collate'
import { foldText } from '../../text/fold'
import { groupByFold } from '../../text/spelling'
import { NOT_SET } from '../../ui/fieldCopy'
import { KEY, spokenKey } from '../../ui/keyName'
import { hasText } from '../catalog/filters'
import { SOURCE_LABEL } from '../recording/recordingPageCopy'
import { LOCATION_LABEL, PLAYERS_LABEL } from './recordingsCopy'
import type { RecordingView } from './useRecordings'

/** One field's filter: every recording, those with the field empty, or those holding a value. */
export type RecordingsFilterPick =
  { kind: 'any' } | { kind: 'not_set' } | { kind: 'is'; value: string }

export const RECORDINGS_FILTER_FIELDS = [
  'source',
  'players',
  'key',
  'location',
  ...TUNING_KEYS,
] as const
export type RecordingsFilterField = (typeof RECORDINGS_FILTER_FIELDS)[number]

export type RecordingsFilters = Record<RecordingsFilterField, RecordingsFilterPick>

/** Each filter's label in the sheet and on its capsule but a tuning's, which `recordingsFilterLabel` gives. */
export const RECORDINGS_FILTER_LABELS: Record<Exclude<RecordingsFilterField, TuningKey>, string> = {
  source: SOURCE_LABEL,
  players: PLAYERS_LABEL,
  key: KEY,
  location: LOCATION_LABEL,
}

/** A filter's label in the sheet for a musician who plays `played`, which decide what a banjo is called. */
export function recordingsFilterLabel(
  field: RecordingsFilterField,
  played: ReadonlySet<Instrument>,
): string {
  return isTuningKey(field)
    ? tuningLabel(tuningKeyInstrument(field), played)
    : RECORDINGS_FILTER_LABELS[field]
}

/** The filters the sheet offers: a tuning only for each instrument played. */
export function visibleRecordingsFilters(
  instruments: ReadonlySet<Instrument>,
): RecordingsFilterField[] {
  return RECORDINGS_FILTER_FIELDS.filter(
    (field) => !isTuningKey(field) || instruments.has(tuningKeyInstrument(field)),
  )
}

/** A patch that returns every filter not offered to Any, so a hidden one never narrows the list. */
export function hiddenRecordingsResets(
  visible: readonly RecordingsFilterField[],
): Partial<RecordingsFilters> {
  return Object.fromEntries(
    RECORDINGS_FILTER_FIELDS.filter((field) => !visible.includes(field)).map((field) => [
      field,
      ANY_PICK,
    ]),
  )
}

/**
 * A set filter's capsule text, which names its field, and a tuning's its instrument alone: "Key: D",
 * "Source: Not Set", "Violin: AEAE".
 */
export function recordingsFilterTokenLabel(
  field: RecordingsFilterField,
  pick: Exclude<RecordingsFilterPick, { kind: 'any' }>,
  played: ReadonlySet<Instrument>,
): string {
  const value = pick.kind === 'not_set' ? NOT_SET : pick.value
  return isTuningKey(field)
    ? withInstrumentLabel(tuningKeyInstrument(field), value, played)
    : `${RECORDINGS_FILTER_LABELS[field]}: ${value}`
}

/** A set filter's capsule text as a screen reader should say it, with a key read in words. */
export function recordingsFilterTokenName(
  field: RecordingsFilterField,
  pick: Exclude<RecordingsFilterPick, { kind: 'any' }>,
  played: ReadonlySet<Instrument>,
): string {
  return field === 'key' && pick.kind === 'is'
    ? `${RECORDINGS_FILTER_LABELS.key}: ${spokenKey(pick.value)}`
    : recordingsFilterTokenLabel(field, pick, played)
}

export const ANY_PICK: RecordingsFilterPick = { kind: 'any' }

/** One pick per field, typed as a complete record. */
function byField(pick: (field: RecordingsFilterField) => RecordingsFilterPick): RecordingsFilters {
  return completeRecord(
    RECORDINGS_FILTER_FIELDS,
    RECORDINGS_FILTER_FIELDS.map((field) => [field, pick(field)] as const),
  )
}

export const DEFAULT_RECORDINGS_FILTERS: RecordingsFilters = byField(() => ANY_PICK)

/** The values each filter offers, from the recordings it narrows. */
export type RecordingFilterChoices = Record<RecordingsFilterField, string[]>

/** The values a recording holds for a field: blank text holds none. */
function heldValues(view: RecordingView, field: RecordingsFilterField): string[] {
  const { recording } = view
  if (field === 'players') return recording.player_names.filter(hasText)
  const value = isTuningKey(field)
    ? tuningForKey(recording.tunings, field)
    : field === 'source'
      ? recording.source_name
      : field === 'location'
        ? view.shownPlace
        : recording.key
  return [value].filter(hasText)
}

/** Whether a recording's location is not set. A point with no name is still a location. */
export const hasNoLocation = ({ recording }: RecordingView): boolean =>
  (recording.place_lat ?? null) === null

/** A test of a recording against a field's pick, with the picked value folded once. */
function pickMatcher(
  field: RecordingsFilterField,
  pick: Exclude<RecordingsFilterPick, { kind: 'any' }>,
): (view: RecordingView) => boolean {
  if (pick.kind === 'is') {
    const picked = foldText(pick.value)
    return (view) => heldValues(view, field).some((value) => foldText(value) === picked)
  }
  if (field === 'location') return hasNoLocation
  return (view) => heldValues(view, field).length === 0
}

/** The recordings every set filter lets through. A player filter keeps a recording that lists the name anywhere. */
export function filterRecordings(
  views: readonly RecordingView[],
  filters: RecordingsFilters,
): RecordingView[] {
  const matchers = RECORDINGS_FILTER_FIELDS.flatMap((field) => {
    const pick = filters[field]
    return pick.kind === 'any' ? [] : [pickMatcher(field, pick)]
  })
  return views.filter((view) => matchers.every((matches) => matches(view)))
}

/** One spelling per value the fold calls the same, the one most recordings hold. */
function distinctValues(views: readonly RecordingView[], field: RecordingsFilterField): string[] {
  return groupByFold(
    views.flatMap((view) => heldValues(view, field)),
    (value) => value,
  ).map(({ shown }) => shown)
}

// A key the grid does not offer, from a newer client, sorts after the grid's keys.
const keyRank = (key: string) => {
  const at = (ALL_KEYS as readonly string[]).indexOf(key)
  return at === -1 ? ALL_KEYS.length : at
}

/** Every source, player, key, location, and tuning the recordings hold, for the filter sheet's choices. */
export function recordingFilterChoices(views: readonly RecordingView[]): RecordingFilterChoices {
  return {
    source: distinctValues(views, 'source').sort(compareNames),
    players: distinctValues(views, 'players').sort(compareNames),
    key: distinctValues(views, 'key').sort((a, b) => keyRank(a) - keyRank(b) || compareNames(a, b)),
    location: distinctValues(views, 'location').sort(compareNames),
    ...byTuningKey((instrument) => distinctValues(views, tuningKey(instrument)).sort(compareNames)),
  }
}

/** How many filters are set: the count on the Filters control and the gate on Reset. */
export function setRecordingsFilterCount(filters: RecordingsFilters): number {
  return RECORDINGS_FILTER_FIELDS.filter((field) => filters[field].kind !== 'any').length
}

function normalizePick(value: unknown): RecordingsFilterPick {
  if (typeof value !== 'object' || value === null) return ANY_PICK
  const pick = value as { kind?: unknown; value?: unknown }
  if (pick.kind === 'not_set') return { kind: 'not_set' }
  if (pick.kind === 'is' && typeof pick.value === 'string' && foldText(pick.value) !== '')
    return { kind: 'is', value: pick.value }
  return ANY_PICK
}

/** The stored filters, with anything unreadable as Any, so a bad row never hides recordings. */
export function normalizeRecordingsFilters(value: unknown): RecordingsFilters {
  const stored = (typeof value === 'object' && value !== null ? value : {}) as Record<
    string,
    unknown
  >
  return byField((field) => normalizePick(stored[field]))
}
