import { ALL_KEYS } from '../../constants'
import type { LocalRecording } from '../../db/types'
import { compareNames } from '../../text/collate'
import { foldText } from '../../text/fold'
import { groupByFold } from '../../text/spelling'
import { NOT_SET } from '../../ui/fieldCopy'
import { KEY, spokenKey } from '../../ui/keyName'
import { hasText } from '../catalog/filters'
import { SOURCE_LABEL } from '../recording/recordingPageCopy'
import { PLAYERS_LABEL } from './recordingsCopy'

/** One field's filter: every recording, those with the field empty, or those holding a value. */
export type RecordingsFilterPick =
  { kind: 'any' } | { kind: 'not_set' } | { kind: 'is'; value: string }

export const RECORDINGS_FILTER_FIELDS = ['source', 'players', 'key'] as const
export type RecordingsFilterField = (typeof RECORDINGS_FILTER_FIELDS)[number]

export type RecordingsFilters = Record<RecordingsFilterField, RecordingsFilterPick>

/** Each Recordings filter's label, in the sheet and on its capsule. */
export const RECORDINGS_FILTER_LABELS: Record<RecordingsFilterField, string> = {
  source: SOURCE_LABEL,
  players: PLAYERS_LABEL,
  key: KEY,
}

/** A set filter's capsule text, which names its field: "Key: D", "Source: Not Set". */
export function recordingsFilterTokenLabel(
  field: RecordingsFilterField,
  pick: Exclude<RecordingsFilterPick, { kind: 'any' }>,
): string {
  return `${RECORDINGS_FILTER_LABELS[field]}: ${pick.kind === 'not_set' ? NOT_SET : pick.value}`
}

/** A set filter's capsule text as a screen reader should say it, with a key read in words. */
export function recordingsFilterTokenName(
  field: RecordingsFilterField,
  pick: Exclude<RecordingsFilterPick, { kind: 'any' }>,
): string {
  return field === 'key' && pick.kind === 'is'
    ? `${RECORDINGS_FILTER_LABELS.key}: ${spokenKey(pick.value)}`
    : recordingsFilterTokenLabel(field, pick)
}

export const ANY_PICK: RecordingsFilterPick = { kind: 'any' }

export const DEFAULT_RECORDINGS_FILTERS: RecordingsFilters = {
  source: ANY_PICK,
  players: ANY_PICK,
  key: ANY_PICK,
}

/** The values each filter offers, from the recordings it narrows. */
export interface RecordingFilterChoices {
  sources: string[]
  players: string[]
  keys: string[]
}

/** The values a recording holds for a field: blank text holds none. */
function heldValues(recording: LocalRecording, field: RecordingsFilterField): string[] {
  const values =
    field === 'players'
      ? recording.player_names
      : [field === 'source' ? recording.source_name : recording.key]
  return values.filter(hasText)
}

/** A test of a recording's values against the pick, with the picked value folded once. */
function pickMatcher(pick: RecordingsFilterPick): (values: readonly string[]) => boolean {
  if (pick.kind === 'any') return () => true
  if (pick.kind === 'not_set') return (values) => values.length === 0
  const picked = foldText(pick.value)
  return (values) => values.some((value) => foldText(value) === picked)
}

/** The recordings every set filter lets through. A player filter keeps a recording that lists the name anywhere. */
export function filterRecordings(
  recordings: readonly LocalRecording[],
  filters: RecordingsFilters,
): LocalRecording[] {
  const matchers = RECORDINGS_FILTER_FIELDS.map(
    (field) => [field, pickMatcher(filters[field])] as const,
  )
  return recordings.filter((recording) =>
    matchers.every(([field, matches]) => matches(heldValues(recording, field))),
  )
}

/** One spelling per value the fold calls the same, the one most recordings hold. */
function distinctValues(
  recordings: readonly LocalRecording[],
  field: RecordingsFilterField,
): string[] {
  return groupByFold(
    recordings.flatMap((recording) => heldValues(recording, field)),
    (value) => value,
  ).map(({ shown }) => shown)
}

// A key the grid does not offer, from a newer client, sorts after the grid's keys.
const keyRank = (key: string) => {
  const at = (ALL_KEYS as readonly string[]).indexOf(key)
  return at === -1 ? ALL_KEYS.length : at
}

/** Every source, player, and key the recordings hold, for the filter sheet's choices. */
export function recordingFilterChoices(
  recordings: readonly LocalRecording[],
): RecordingFilterChoices {
  return {
    sources: distinctValues(recordings, 'source').sort(compareNames),
    players: distinctValues(recordings, 'players').sort(compareNames),
    keys: distinctValues(recordings, 'key').sort(
      (a, b) => keyRank(a) - keyRank(b) || compareNames(a, b),
    ),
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
  return {
    source: normalizePick(stored.source),
    players: normalizePick(stored.players),
    key: normalizePick(stored.key),
  }
}
