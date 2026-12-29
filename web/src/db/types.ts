import type {
  EntitlementRow,
  ListItemRow,
  ListRow,
  PlaceRow,
  PlayEventRow,
  PracticeSessionRow,
  RecordingLinkRow,
  RecordingLoopRow,
  RecordingRow,
  RowRef,
  ScanRow,
  ScanViewRow,
  StatusChangeRow,
  TableName,
  TuneRow,
  UserSettingsRow,
  UserTuneRow,
} from '../api/types'
import {
  INSTRUMENTS,
  type Instrument,
  type PlayFirst,
  type Provider,
  RECORDING_PRECISIONS,
  type RecordingPrecision,
  STATUSES,
  type TuneStatus,
  USER_SETTINGS_RANGES,
} from '../api/vocabulary'

export type { RowRef, TableName }

/** The tables the main pull syncs and the device stores row by row. The event tables
 * arrive through their own pull and are written only by inserts. Entitlements arrive in
 * the main pull too but are stored apart, one row the server alone writes. */
export type SyncTableName = Exclude<
  TableName,
  'play_events' | 'practice_sessions' | 'scan_views' | 'entitlements'
>

export const TABLE_NAMES = [
  'tunes',
  'user_tunes',
  'lists',
  'list_items',
  'recording_links',
  'places',
  'recordings',
  'scans',
  'recording_loops',
  'user_settings',
] as const satisfies readonly SyncTableName[]

export function isSyncTable(name: TableName): name is SyncTableName {
  return (TABLE_NAMES as readonly string[]).includes(name)
}

/** The insert-only tables this device records and pushes. A queued one never schedules a sync. */
export const EVENT_TABLES = [
  'play_events',
  'practice_sessions',
  'scan_views',
] as const satisfies readonly Exclude<TableName, SyncTableName>[]
export type EventTable = (typeof EVENT_TABLES)[number]

export function isEventTable(name: TableName): name is EventTable {
  return (EVENT_TABLES as readonly string[]).includes(name)
}

/** The tables whose rows own a file: a recording's audio and a scan's image. Only their changes wait
 * in the outbox when the server refuses them for the plan. */
export const FILE_TABLES = ['recordings', 'scans'] as const satisfies readonly TableName[]
export type FileTable = (typeof FILE_TABLES)[number]

export function isFileTable(name: TableName): boolean {
  return (FILE_TABLES as readonly string[]).includes(name)
}

/** One string per row of one table, to key a map or set of rows across tables. */
export function rowKey(table: string, id: string): string {
  return `${table}:${id}`
}

/** Every table this device stores: the synced ones, the event stores, and entitlements. */
export type StoredTableName = SyncTableName | EventTable | 'entitlements'

export function isInstrument(value: unknown): value is Instrument {
  return typeof value === 'string' && (INSTRUMENTS as readonly string[]).includes(value)
}

export function isRecordingPrecision(value: unknown): value is RecordingPrecision {
  return typeof value === 'string' && (RECORDING_PRECISIONS as readonly string[]).includes(value)
}

// The server sets ownership from the token; local rows never carry it.
const OWNERSHIP_KEYS = ['owner_user_id', 'user_id', 'added_by_user_id'] as const
type OwnershipKey = (typeof OWNERSHIP_KEYS)[number]

// A pulled row may carry a value from a server newer than this client, so the local copy
// keeps every server vocabulary as a plain string and reads it through a guard such as
// isInstrument. The contract's unions stay the type of what this client itself offers. The
// widening covers every string literal on a row, not only the vocabularies.
type Loosen<T> = T extends string ? string : T extends readonly (infer Item)[] ? Loosen<Item>[] : T

export type Local<Row> = {
  [Key in keyof Omit<Row, OwnershipKey>]: Loosen<Omit<Row, OwnershipKey>[Key]>
}

export type LocalTune = Local<TuneRow>
export type LocalUserTune = Local<UserTuneRow>
export type LocalRecordingLink = Local<RecordingLinkRow>
export type LocalList = Local<ListRow>
export type LocalListItem = Local<ListItemRow>
export type AIPermission = 'ai_photos_allowed' | 'ai_text_allowed'
// A row stored before the server sent the AI answers, or made on this device, holds none. A
// missing answer means not allowed.
export type LocalUserSettings = Local<Omit<UserSettingsRow, AIPermission>> &
  Partial<Local<Pick<UserSettingsRow, AIPermission>>>
// Pull always carries both recorded fields, so the local row holds them, null when unknown.
export type LocalRecording = Local<Omit<RecordingRow, 'recorded_at' | 'recorded_precision'>> &
  Local<Required<Pick<RecordingRow, 'recorded_at' | 'recorded_precision'>>>
export type LocalPlace = Local<PlaceRow>
export type LocalRecordingLoop = Local<RecordingLoopRow>
export type LocalScan = Local<ScanRow>
export type LocalEntitlement = Local<EntitlementRow>

// An event recorded here has no server_seq until its push result writes the stored row back.
type Unpushed<Row> = Omit<Local<Row>, 'server_seq'> & { server_seq?: number }

export type LocalPlayEvent = Unpushed<PlayEventRow>
export type LocalPracticeSession = Unpushed<PracticeSessionRow>
export type LocalScanView = Unpushed<ScanViewRow>
export type LocalStatusChange = Local<StatusChangeRow>
/** An event this device records and pushes. */
export type LocalEvent = LocalPlayEvent | LocalPracticeSession | LocalScanView

/** What AI may read, each with an answer of its own. */
export type AIReadKind = 'photos' | 'text'

export const AI_PERMISSIONS: Readonly<Record<AIReadKind, AIPermission>> = {
  photos: 'ai_photos_allowed',
  text: 'ai_text_allowed',
}

/** The settings fields that hold an answer about AI. */
export const AI_ANSWERS: readonly AIPermission[] = Object.values(AI_PERMISSIONS)

/** Whether the person allowed AI to read this kind. A missing row or answer means no. */
export function isAIAllowed(row: LocalUserSettings | null | undefined, kind: AIReadKind): boolean {
  return !!row && !row.deleted_at && row[AI_PERMISSIONS[kind]] === true
}

/** Whether the person allowed AI to read at least one kind. */
export function isAnyAIAllowed(row: LocalUserSettings | null | undefined): boolean {
  return !!row && !row.deleted_at && AI_ANSWERS.some((answer) => row[answer] === true)
}

/** The instruments a settings row holds, or null when there is no usable row. */
export function storedInstruments(
  row: LocalUserSettings | null | undefined,
): readonly string[] | null {
  if (!row || row.deleted_at || !Array.isArray(row.instruments)) return null
  return [...new Set(row.instruments)]
}

/**
 * Every provider a tune can be searched on, all but the generic `other` link, in the order the
 * API groups results: services that play inline first. Stored lists and summaries follow it, as
 * the server and the Apple client do.
 */
export const SEARCHABLE_PROVIDERS: readonly Provider[] = [
  'apple_music',
  'tidal',
  'internet_archive',
  'slippery_hill',
  'youtube',
  'spotify',
  'bandcamp',
  'soundcloud',
]

/**
 * Every service value a settings row holds: known searchable ones in that order, then
 * values this client does not know, so a newer client's choice survives a write. `other` is
 * never kept. A missing row or field means every searchable service; an empty list stays empty.
 */
export function storedSearchProviderValues(row: LocalUserSettings | null | undefined): string[] {
  if (!row || row.deleted_at || !Array.isArray(row.search_providers)) {
    return [...SEARCHABLE_PROVIDERS]
  }
  const chosen = new Set<string>(row.search_providers)
  const known = SEARCHABLE_PROVIDERS.filter((provider) => chosen.has(provider))
  const unknown = [...chosen].filter(
    (value) => value !== 'other' && !SEARCHABLE_PROVIDERS.some((provider) => provider === value),
  )
  return [...known, ...unknown]
}

/** The known services a settings row searches, in provider order. */
export function storedSearchProviders(row: LocalUserSettings | null | undefined): Provider[] {
  const values = new Set(storedSearchProviderValues(row))
  return SEARCHABLE_PROVIDERS.filter((provider) => values.has(provider))
}

/** The play-first choice a settings row without a usable value stands for. */
export const DEFAULT_PLAY_FIRST: PlayFirst = 'recordings'

/**
 * The play-first value to write back: the stored one even when this client does not know it,
 * so a newer client's choice survives a write, or the default when there is none.
 */
export function storedPlayFirstValue(row: LocalUserSettings | null | undefined): string {
  return row && !row.deleted_at && typeof row.play_first === 'string'
    ? row.play_first
    : DEFAULT_PLAY_FIRST
}

/** The genre a new tune starts with, or null when it starts with none. */
export function storedNewTuneGenre(row: LocalUserSettings | null | undefined): string | null {
  return row && !row.deleted_at && typeof row.new_tune_genre === 'string'
    ? row.new_tune_genre
    : null
}

/** The status a new tune starts with, or want to learn when there is no usable value. */
export function storedNewTuneStatus(row: LocalUserSettings | null | undefined): TuneStatus {
  return STATUSES.find((value) => value === row?.new_tune_status) ?? 'want_to_learn'
}

/** The new-tune status to write back, keeping a value this client does not know. */
export function storedNewTuneStatusValue(row: LocalUserSettings | null | undefined): string {
  return row && !row.deleted_at && typeof row.new_tune_status === 'string'
    ? row.new_tune_status
    : storedNewTuneStatus(null)
}

/** The reference pitch for A4 when a settings row holds none. */
export const TUNER_A4_HZ_DEFAULT = 440

/** The reference pitch a settings row holds, or 440 Hz when it is missing or outside the range. */
export function storedTunerA4Hz(row: LocalUserSettings | null | undefined): number {
  const hz = row && !row.deleted_at ? row.tuner_a4_hz : undefined
  const { min, max } = USER_SETTINGS_RANGES.tuner_a4_hz
  return typeof hz === 'number' && Number.isInteger(hz) && hz >= min && hz <= max
    ? hz
    : TUNER_A4_HZ_DEFAULT
}

export interface LocalRows {
  tunes: LocalTune
  user_tunes: LocalUserTune
  lists: LocalList
  list_items: LocalListItem
  recording_links: LocalRecordingLink
  places: LocalPlace
  recordings: LocalRecording
  scans: LocalScan
  recording_loops: LocalRecordingLoop
  user_settings: LocalUserSettings
}
export type LocalRow = LocalRows[SyncTableName]

export interface OutboxEntry {
  seq?: number
  table: TableName
  row_id: string
  op: 'upsert' | 'delete'
  updated_at: string
  data: Record<string, unknown> | null
  /** The rows the device deleted locally because it deleted this row, so the server can send
   * back any of them it still holds live. Left out when there are none. */
  cascaded?: RowRef[]
  /** True on an upsert a tune's revival queued to send a row again, not the musician's own
   * edit: it never brings a tune back, and a refusal of it is no lost edit. Sent as `resent`.
   * Any later write of the row replaces the entry and drops it. */
  resend?: boolean
  /** On a settings upsert, when the person gave each AI answer in `data`, as the `updated_at` of
   * that write. `data` holds no other answer: a push of an old one would replace an answer given
   * on another device, and the server lets a no win even from an older push. */
  answered_at?: Partial<Record<AIPermission, string>>
}

export interface MetaEntry {
  key: string
  value: unknown
}

// The upload and transcode pipeline computes these for a recording or a scan; the
// client only reads them.
const RECORDING_PIPELINE_KEYS = [
  'state',
  'duration_ms',
  'playback_mime',
  'playback_bytes',
  'error',
  'source_duration_ms',
  'playback_start_ms',
  'playback_end_ms',
  'playback_rev',
  'peaks_rev',
  'file_bytes',
  'split_completed_id',
] as const

const BOOKKEEPING_KEYS = [
  'id',
  'updated_at',
  'deleted_at',
  'server_seq',
  ...OWNERSHIP_KEYS,
] as const

/** The client-editable fields of a row, the only thing a push upsert may carry. */
export function toChangeData(
  row: LocalRow | LocalEvent,
  table: TableName,
): Record<string, unknown> {
  const data: Record<string, unknown> = { ...row }
  for (const key of BOOKKEEPING_KEYS) delete data[key]
  // Only recording and scan rows carry these; a practice session's duration_ms is its own data.
  if (table === 'recordings' || table === 'scans') {
    for (const key of RECORDING_PIPELINE_KEYS) delete data[key]
  }
  return data
}

/** A server row without its ownership columns, ready to store locally. */
export function stripOwnership<Row extends object>(row: Row): Local<Row> {
  const local: Record<string, unknown> = { ...(row as Record<string, unknown>) }
  for (const key of OWNERSHIP_KEYS) delete local[key]
  return local as Local<Row>
}

/** A tune with this account's row for it, as the catalog and every tune list show it. */
export interface CatalogEntry {
  tune: LocalTune
  userTune: LocalUserTune
}

/** A catalog entry that knows whether the tune has a recording or a link, deleted ones aside. */
export interface CatalogEntryWithAudio extends CatalogEntry {
  hasAudio: boolean
}
