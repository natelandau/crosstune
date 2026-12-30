import { TIME_SIGNATURES, type Instrument } from '../../api/vocabulary'
import type { BulkPatch } from '../../commands/bulk'
import { isTuneStatus } from '../../domain/status'
import {
  byTuningKey,
  isTuningKey,
  TUNING_KEYS,
  tuningEntry,
  tuningKeyInstrument,
  type TuningKey,
} from '../../domain/instruments'
import { DETAIL_LABELS } from '../tune/detailFields'
import { isMode } from '../tune/keyMode'
import { NAME_LIMITS } from '../../commands/names'
import { sameText } from '../../text/fold'
import { applyNameChange, replaceName, type NameListChange } from '../../text/names'
import type { CatalogEntry } from '../../db/types'

export const EDIT_FIELDS = [
  'status',
  'key',
  'mode',
  ...TUNING_KEYS,
  'genre',
  'tune_type',
  'time_signature',
  'part_structure',
  'composer',
  'is_crooked',
  'learned_from',
  'learned_on',
] as const

export type EditField = (typeof EDIT_FIELDS)[number]

/** The instrument whose tuning a field edits, or undefined for a column. */
export function tuningInstrument(field: EditField): Instrument | undefined {
  return tuningKeyInstrument(field)
}

/** Each field's label but a tuning's, which names its instrument. */
export const EDIT_FIELD_LABELS: Record<Exclude<EditField, TuningKey>, string> = {
  status: 'Status',
  key: 'Key',
  mode: DETAIL_LABELS.mode,
  genre: DETAIL_LABELS.genre,
  tune_type: DETAIL_LABELS.tune_type,
  time_signature: DETAIL_LABELS.time_signature,
  part_structure: DETAIL_LABELS.part_structure,
  composer: DETAIL_LABELS.composer,
  is_crooked: DETAIL_LABELS.is_crooked,
  learned_from: DETAIL_LABELS.learned_from,
  learned_on: DETAIL_LABELS.learned_on,
}

/** A choice field is picked from a list, a date field is typed, a names field holds a list. */
export const FIELD_KINDS: Record<EditField, 'choice' | 'date' | 'boolean' | 'names'> = {
  status: 'choice',
  key: 'choice',
  mode: 'choice',
  ...byTuningKey(() => 'choice' as const),
  genre: 'choice',
  tune_type: 'choice',
  time_signature: 'choice',
  part_structure: 'choice',
  composer: 'names',
  is_crooked: 'boolean',
  learned_from: 'names',
  learned_on: 'date',
}

const USER_TUNE_FIELDS = ['status', 'learned_from', 'learned_on'] as const satisfies EditField[]

type UserTuneField = (typeof USER_TUNE_FIELDS)[number]

function isUserTuneField(field: EditField): field is UserTuneField {
  return USER_TUNE_FIELDS.some((userField) => userField === field)
}

/** The fields that hold a list of names, edited as the names every selected tune shares. */
export type NamesField = Extract<EditField, 'composer' | 'learned_from'>

export const isNamesField = (field: EditField): field is NamesField =>
  FIELD_KINDS[field] === 'names'

/**
 * What a field reads across the tunes. A names field reads the names every tune has; when there
 * are none, `hasNamesLeft` tells Mixed from empty.
 */
export type Summary =
  | { kind: 'shared'; value: string | boolean }
  | { kind: 'mixed' }
  | { kind: 'empty' }
  | { kind: 'names'; names: string[] }

/**
 * A names field's edit: the names as edited, and the shared names they were edited from, so a
 * name a sync adds to every tune meanwhile is never taken off as though the user removed it.
 */
export interface NamesEdit {
  names: string[]
  base: string[]
}

/**
 * A string for text, select, and date fields, a boolean for yes or no, null to clear, and a
 * `NamesEdit` for a names field.
 */
export type TouchedValue = string | boolean | null | NamesEdit

export const isNamesEdit = (value: TouchedValue | undefined): value is NamesEdit =>
  typeof value === 'object' && value !== null

/** The edit with a name renamed everywhere carried into both its names and its base. */
export const renamedEdit = (edit: NamesEdit, from: string, to: string): NamesEdit => ({
  names: replaceName(edit.names, from, to),
  base: replaceName(edit.base, from, to),
})
export type Touched = Partial<Record<EditField, TouchedValue>>

// A server row can carry a value from a schema version this client predates;
// fall back to empty rather than trust it as one of this client's known options.
function fieldValue(entry: CatalogEntry, field: EditField): string | boolean | null {
  if (isTuningKey(field)) {
    const instrument = tuningKeyInstrument(field)
    return instrument ? tuningEntry(entry.tune.tunings, instrument).tuning : null
  }
  if (field === 'mode') {
    const modes = entry.tune.modes.filter(isMode)
    return modes.length > 0 ? modes.join(', ') : null
  }
  const value: unknown = isUserTuneField(field) ? entry.userTune[field] : entry.tune[field]
  if (typeof value !== 'string' && typeof value !== 'boolean') return null
  if (field === 'time_signature')
    return TIME_SIGNATURES.some((signature) => signature === value) ? value : null
  if (field === 'status') return typeof value === 'string' && isTuneStatus(value) ? value : null
  return value
}

const namesOf = (entry: CatalogEntry, field: NamesField): readonly string[] =>
  field === 'composer' ? entry.tune.composer_names : entry.userTune.learned_from_names

/**
 * The names every list holds, compared with `sameText`, in the first list's order and spelling.
 * Call it to show the names a batch edit can remove from every selected tune.
 */
export function commonNames(lists: readonly (readonly string[])[]): string[] {
  const [first = [], ...rest] = lists
  return first.filter((name) => rest.every((list) => list.some((each) => sameText(each, name))))
}

export function summarize(entries: readonly CatalogEntry[]): Record<EditField, Summary> {
  const summaries: Partial<Record<EditField, Summary>> = {}
  for (const field of EDIT_FIELDS) {
    if (isNamesField(field)) {
      summaries[field] = {
        kind: 'names',
        names: commonNames(entries.map((entry) => namesOf(entry, field))),
      }
      continue
    }
    const values = entries.map((entry) => fieldValue(entry, field))
    const first = values[0] ?? null
    if (!values.every((value) => value === first)) summaries[field] = { kind: 'mixed' }
    else summaries[field] = first === null ? { kind: 'empty' } : { kind: 'shared', value: first }
  }
  if (!hasEveryField(summaries)) throw new Error('An edit field is missing its summary')
  return summaries
}

function hasEveryField<T>(record: Partial<Record<EditField, T>>): record is Record<EditField, T> {
  return EDIT_FIELDS.every((field) => record[field] !== undefined)
}

/** Every field, except a tuning for an instrument the user does not play that no selected tune fills. */
export function visibleEditFields(
  entries: readonly CatalogEntry[],
  instruments: ReadonlySet<Instrument>,
): EditField[] {
  return EDIT_FIELDS.filter((field) => {
    const instrument = tuningInstrument(field)
    if (!instrument) return true
    return (
      instruments.has(instrument) ||
      entries.some((entry) => tuningEntry(entry.tune.tunings, instrument).tuning !== null)
    )
  })
}

function normalize(value: string | boolean | null): string | boolean | null {
  return typeof value === 'string' ? value.trim() || null : value
}

/**
 * The names `edited` adds to and removes from `shared`, compared by exact spelling, so a name
 * respelled in another case is removed and added again rather than lost.
 */
function nameChange(shared: readonly string[], edited: readonly string[]): NameListChange {
  return {
    add: edited.filter((name) => !shared.includes(name)),
    remove: shared.filter((name) => !edited.includes(name)),
  }
}

/** The length of the fullest selected tune's list of `field` names, with `edit` applied. */
function fullestCount(
  entries: readonly CatalogEntry[],
  field: NamesField,
  edit: NamesEdit | undefined,
): number {
  const change = edit ? nameChange(edit.base, edit.names) : { add: [], remove: [] }
  return entries.reduce(
    (most, entry) => Math.max(most, applyNameChange(namesOf(entry, field), change).length),
    0,
  )
}

/**
 * How many more names `field` can take before the fullest selected tune's list, with `edit`
 * applied, passes the API's limit. Call it so the batch sheet never adds a name a tune cannot hold.
 */
export function namesRoom(
  entries: readonly CatalogEntry[],
  field: NamesField,
  edit: NamesEdit | undefined,
): number {
  return NAME_LIMITS.count - fullestCount(entries, field, edit)
}

/**
 * True when a selected tune still has a name once `edit` is applied. Call it for a row with no
 * shared name, to tell Mixed from Not Set.
 */
export function hasNamesLeft(
  entries: readonly CatalogEntry[],
  field: NamesField,
  edit: NamesEdit | undefined,
): boolean {
  return fullestCount(entries, field, edit) > 0
}

/**
 * True when saving the value would leave every selected tune as it is. Compares the
 * raw value, not the trimmed one that is saved, so a trailing space typed mid-edit does
 * not snap a text field back to untouched.
 */
export function isUnchanged(summary: Summary, value: TouchedValue): boolean {
  if (isNamesEdit(value)) {
    const { add, remove } = nameChange(value.base, value.names)
    return add.length === 0 && remove.length === 0
  }
  if (value === null || value === '') return summary.kind === 'empty'
  return summary.kind === 'shared' && summary.value === value
}

/**
 * The write the touched fields make. A names field writes the names its edit added to and removed
 * from the shared names it started from, so a name only some tunes hold stays as it is.
 */
export function toPatch(touched: Touched): BulkPatch {
  const tune: NonNullable<BulkPatch['tune']> = {}
  const userTune: NonNullable<BulkPatch['userTune']> = {}
  const tunings: Partial<Record<Instrument, string | null>> = {}
  for (const field of EDIT_FIELDS) {
    const raw = touched[field]
    if (raw === undefined) continue
    if (isNamesEdit(raw)) {
      const change = nameChange(raw.base, raw.names)
      if (change.add.length === 0 && change.remove.length === 0) continue
      if (field === 'composer') tune.composer_names = change
      if (field === 'learned_from') userTune.learned_from_names = change
      continue
    }
    const value = normalize(raw)
    const text = typeof value === 'string' ? value : null
    if (isTuningKey(field)) {
      const instrument = tuningKeyInstrument(field)
      if (instrument) tunings[instrument] = text
      continue
    }
    // A value outside a field's vocabulary is skipped, so it never reaches the outbox.
    switch (field) {
      case 'status':
        if (text !== null && isTuneStatus(text)) userTune.status = text
        break
      case 'learned_on':
        userTune[field] = text
        break
      case 'mode':
        if (text === null) tune.modes = []
        else if (isMode(text)) tune.modes = [text]
        break
      case 'time_signature': {
        const signature = TIME_SIGNATURES.find((known) => known === text)
        if (text === null || signature) tune.time_signature = signature ?? null
        break
      }
      case 'is_crooked':
        if (typeof value === 'boolean') tune.is_crooked = value
        break
      case 'key':
      case 'genre':
      case 'tune_type':
      case 'part_structure':
        tune[field] = text
        break
    }
  }
  const patch: BulkPatch = { tune, userTune }
  if (Object.keys(tunings).length > 0) patch.tunings = tunings
  return patch
}
