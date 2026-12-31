import type {
  BytesBucket,
  CountBucket,
  DurationBucket,
  ListenedBucket,
  SpeedBucket,
} from './buckets'
import { ISOLATE_EFFECTS, type IsolateEffect } from '../api/vocabulary'
import { DISPLAY_MODES, FORM_FACTORS } from './superProperties'

export const SOURCES = [
  'catalog',
  'tune',
  'list',
  'recordings',
  'recording',
  'player',
  'any_screen',
  'search',
  'command',
  'share',
  'widget',
  'stats',
  'recordings_map',
] as const
export const ORIGINS = ['recorded', 'imported', 'archive'] as const
export const KINDS = ['recorded', 'imported', 'archive', 'link'] as const
export const QUEUES = ['single', 'playlist', 'tune'] as const
export const TRIGGERS = ['chosen', 'auto_advance', 'skip', 'previous'] as const
export const ENDED_BYS = ['finished', 'skipped', 'paused', 'closed'] as const
export const REPEATS = ['off', 'list', 'tune'] as const
export const PRESENTATIONS = ['sheet', 'panel'] as const
export const QUEUE_ENDS = ['finished', 'closed', 'replaced'] as const
const FILED_SOURCES = ['unfiled', 'other_tune'] as const
const SORTS = ['title', 'added', 'modified', 'played'] as const
const BULK_ACTIONS = ['status', 'edit', 'archive', 'delete'] as const
export const FAILURE_REASONS = [
  'network',
  'storage_full',
  'auth_expired',
  'server_error',
  'other',
] as const
export const SERVICES = [
  'youtube',
  'spotify',
  'apple_music',
  'bandcamp',
  'soundcloud',
  'tidal',
  'internet_archive',
  'slippery_hill',
  'other',
] as const
const LINK_VIAS = ['paste', 'find', 'share'] as const
const AUDIO_IMPORT_VIAS = ['files', 'share'] as const
const SCAN_VIAS = ['camera', 'document_scanner', 'photo_library', 'file'] as const
export const TUNE_FIELDS = [
  'title',
  'alternate_titles',
  'status',
  'key',
  'mode',
  'tuning',
  'capo',
  'genre',
  'tune_type',
  'time_signature',
  'part_structure',
  'composer',
  'is_crooked',
  'lyrics',
  'notes',
  'learned_from',
  'learned_on',
] as const
export const RECORDING_FIELDS = ['players', 'source', 'source_link', 'key', 'tunings'] as const
export const NAME_RENAME_SCOPES = ['here', 'everywhere'] as const
export const NAME_FIELDS = ['players', 'learned_from', 'composer'] as const
export const FILTERS = [
  'status',
  'key',
  'tune_type',
  'mode',
  'tuning',
  'genre',
  'time_signature',
  'composer',
  'learned_from',
  'archived',
  'missing',
] as const
export const AUDIO_FORMATS = ['m4a', 'mp3', 'wav', 'aiff', 'flac', 'other'] as const
const EXPORT_FORMATS = ['zip'] as const
const RECORDING_EXPORT_METHODS = ['share', 'save', 'download'] as const
const ARCHIVE_SOURCES = ['slippery_hill'] as const
export const AUDIO_QUALITIES = ['low', 'standard', 'high', 'highest'] as const
export const PLAY_FIRSTS = ['recordings', 'apple_music'] as const
export const IMPORT_ENTRIES = ['settings', 'empty_catalog'] as const
const IMPORT_SOURCES = ['photo', 'google_sheets', 'paste', 'playlist', 'file'] as const
const IMPORT_READERS = ['plain', 'table', 'ai', 'playlist', 'links'] as const
const IMPORT_READ_FAILURES = [
  'offline',
  'refused',
  'timed_out',
  'not_configured',
  'free_limit',
  'daily_limit',
  'monthly_limit',
  'private_playlist',
  'unreadable_file',
  'other',
] as const
const AI_READING_KINDS = ['photos', 'text'] as const
const IMPORT_LISTS = ['none', 'new', 'existing'] as const
export const PREMIUM_REASONS = ['recordings', 'scans', 'plan', 'ai_reads'] as const
export const PREMIUM_ACTIONS = [
  'record',
  'import_audio',
  'save_archive_recording',
  'open_recording',
  'retry_recording',
  'view_plan',
] as const
export const PURCHASE_PERIODS = ['annual', 'monthly'] as const
const PURCHASE_FAILURES = ['cancelled', 'error', 'pending'] as const
const APPEARANCES = ['system', 'light', 'dark'] as const
export const TUNE_STATUSES = ['known', 'learning', 'want_to_learn'] as const
export const INSTRUMENTS = [
  'violin',
  'five_string_banjo',
  'tenor_banjo',
  'guitar',
  'mandolin',
  'bouzouki',
  'mountain_dulcimer',
] as const
const LOCATION_METHODS = [
  'search',
  'suggestion',
  'nearby',
  'saved',
  'current_location',
  'pin',
] as const
const RECORDING_PAGE_LAYOUTS = ['details', 'practice', 'wide'] as const
const SAVED_LOCATION_METHODS = ['nearby', 'search', 'custom'] as const
const WALKTHROUGH_PAGES = [
  'catalog',
  'key_and_tuning',
  'tune',
  'recording',
  'practice',
  'start',
] as const
/** The one-time tips, the plan's `app_tip` enum. */
export const APP_TIPS = [
  'tune_actions',
  'list_order',
  'loops',
  'archived_tunes',
  'tune_details',
  'recording_actions',
] as const

/** The plan's `screen` enum without the iPad practice screen, which only the Apple apps have. */
export const SCREENS = [
  'welcome',
  'catalog',
  'tune',
  'lists',
  'list',
  'recordings',
  'recordings_map',
  'recording',
  'find_recordings',
  'settings',
  'stats',
  'tuner',
] as const

/** The plan's `setting` enum without `capture_channels`, `play_first`, and `app_lock`, which only the Apple apps send. */
export const SETTING_NAMES = [
  'instruments',
  'audio_quality',
  'search_providers',
  'appearance',
  'text_size',
  'tuner_a4_hz',
  'download_all',
  'new_tune_status',
  'new_tune_genre_set',
  'read_lists_with_ai',
] as const

/** Each enum shared with the plan, keyed by the plan's name, so the contract test can compare them. */
export const ENUMS = {
  form_factor: FORM_FACTORS,
  display_mode: DISPLAY_MODES,
  source: SOURCES,
  origin: ORIGINS,
  kind: KINDS,
  queue: QUEUES,
  trigger: TRIGGERS,
  ended_by: ENDED_BYS,
  repeat: REPEATS,
  presentation: PRESENTATIONS,
  queue_end: QUEUE_ENDS,
  isolate_effect: ISOLATE_EFFECTS,
  filed_from: FILED_SOURCES,
  sort: SORTS,
  bulk_action: BULK_ACTIONS,
  failure_reason: FAILURE_REASONS,
  service: SERVICES,
  link_via: LINK_VIAS,
  audio_import_via: AUDIO_IMPORT_VIAS,
  scan_via: SCAN_VIAS,
  tune_field: TUNE_FIELDS,
  recording_field: RECORDING_FIELDS,
  name_rename_scope: NAME_RENAME_SCOPES,
  name_field: NAME_FIELDS,
  filter: FILTERS,
  audio_format: AUDIO_FORMATS,
  export_format: EXPORT_FORMATS,
  recording_export_method: RECORDING_EXPORT_METHODS,
  archive_source: ARCHIVE_SOURCES,
  audio_quality: AUDIO_QUALITIES,
  play_first: PLAY_FIRSTS,
  appearance: APPEARANCES,
  import_entry: IMPORT_ENTRIES,
  import_source: IMPORT_SOURCES,
  import_reader: IMPORT_READERS,
  import_read_failure: IMPORT_READ_FAILURES,
  ai_reading_kind: AI_READING_KINDS,
  import_list: IMPORT_LISTS,
  premium_reason: PREMIUM_REASONS,
  premium_action: PREMIUM_ACTIONS,
  purchase_period: PURCHASE_PERIODS,
  purchase_failure: PURCHASE_FAILURES,
  tune_status: TUNE_STATUSES,
  instrument: INSTRUMENTS,
  location_method: LOCATION_METHODS,
  recording_page_layout: RECORDING_PAGE_LAYOUTS,
  saved_location_method: SAVED_LOCATION_METHODS,
  walkthrough_page: WALKTHROUGH_PAGES,
  app_tip: APP_TIPS,
} as const

export type Source = (typeof SOURCES)[number]
export type Origin = (typeof ORIGINS)[number]
export type Kind = (typeof KINDS)[number]
export type Queue = (typeof QUEUES)[number]
export type Trigger = (typeof TRIGGERS)[number]
export type EndedBy = (typeof ENDED_BYS)[number]
export type Repeat = (typeof REPEATS)[number]
export type Presentation = (typeof PRESENTATIONS)[number]
export type QueueEnd = (typeof QUEUE_ENDS)[number]
export type FiledFrom = (typeof FILED_SOURCES)[number]
export type Sort = (typeof SORTS)[number]
export type BulkAction = (typeof BULK_ACTIONS)[number]
export type FailureReason = (typeof FAILURE_REASONS)[number]
export type Service = (typeof SERVICES)[number]
export type LinkVia = (typeof LINK_VIAS)[number]
export type AudioImportVia = (typeof AUDIO_IMPORT_VIAS)[number]
export type ScanVia = (typeof SCAN_VIAS)[number]
export type TuneField = (typeof TUNE_FIELDS)[number]
export type RecordingField = (typeof RECORDING_FIELDS)[number]
export type NameRenameScope = (typeof NAME_RENAME_SCOPES)[number]
export type NameField = (typeof NAME_FIELDS)[number]
export type Filter = (typeof FILTERS)[number]
export type AudioFormat = (typeof AUDIO_FORMATS)[number]
export type ExportFormat = (typeof EXPORT_FORMATS)[number]
export type RecordingExportMethod = (typeof RECORDING_EXPORT_METHODS)[number]
export type ArchiveSource = (typeof ARCHIVE_SOURCES)[number]
export type AudioQuality = (typeof AUDIO_QUALITIES)[number]
export type PlayFirst = (typeof PLAY_FIRSTS)[number]
export type ImportEntry = (typeof IMPORT_ENTRIES)[number]
/** The kind of place that the tunes of an import come from. */
export type ImportSource = (typeof IMPORT_SOURCES)[number]
export type ImportReader = (typeof IMPORT_READERS)[number]
export type ImportReadFailure = (typeof IMPORT_READ_FAILURES)[number]
export type AIReadingKind = (typeof AI_READING_KINDS)[number]
export type ImportList = (typeof IMPORT_LISTS)[number]
/** The plan's `premium_reason` enum without `scans`, since every plan opens scans here. */
export type PremiumReason = Exclude<(typeof PREMIUM_REASONS)[number], 'scans'>
export type PremiumAction = (typeof PREMIUM_ACTIONS)[number]
export type PurchasePeriod = (typeof PURCHASE_PERIODS)[number]
export type PurchaseFailure = (typeof PURCHASE_FAILURES)[number]
export type Appearance = (typeof APPEARANCES)[number]
export type TuneStatus = (typeof TUNE_STATUSES)[number]
export type Instrument = (typeof INSTRUMENTS)[number]
export type RecordingPageLayout = (typeof RECORDING_PAGE_LAYOUTS)[number]
export type LocationMethod = (typeof LOCATION_METHODS)[number]
export type SavedLocationMethod = (typeof SAVED_LOCATION_METHODS)[number]
/** A page of the first-run walkthrough, as the plan names it. */
export type WalkthroughPageName = (typeof WALKTHROUGH_PAGES)[number]
export type TipName = (typeof APP_TIPS)[number]
export type Screen = (typeof SCREENS)[number]
export type SettingName = (typeof SETTING_NAMES)[number]

/** A setting change, discriminated on `setting` so each value has the plan's type for it. */
export type SettingChange =
  | { setting: 'instruments'; value: Instrument[] }
  | { setting: 'audio_quality'; value: AudioQuality }
  | { setting: 'search_providers'; value: Service[] }
  | { setting: 'appearance'; value: Appearance }
  | { setting: 'text_size'; value: number }
  | { setting: 'tuner_a4_hz'; value: number }
  | { setting: 'download_all'; value: boolean }
  | { setting: 'new_tune_status'; value: TuneStatus }
  | { setting: 'new_tune_genre_set'; value: boolean }
  | { setting: 'read_lists_with_ai'; value: boolean }

/** The plan's `text_size` value for a text size: the step from regular. */
export function textSizeOffset(size: 'compact' | 'regular' | 'large'): number {
  if (size === 'compact') return -1
  return size === 'large' ? 1 : 0
}

type Empty = Record<string, never>

/** Every plan event the web sends, by name. Optional IDs are left out when absent. */
export interface EventProps {
  signed_in: Empty
  signed_out: Empty
  account_created: Empty
  account_reason_opened: Empty
  account_deleted: Empty
  account_deletion_started: Empty
  account_deletion_cancelled: Empty
  tune_created: { source: Source; fields_set: TuneField[]; tune_id: string }
  tune_edited: { fields_changed: TuneField[]; tune_id: string }
  tune_status_changed: { from: TuneStatus; to: TuneStatus; tune_id: string }
  tune_archived: { tune_id: string }
  tune_unarchived: { tune_id: string }
  tune_deleted: {
    recordings_count: CountBucket
    recordings_deleted: boolean
    links_count: CountBucket
    scans_count: CountBucket
    tune_id: string
  }
  bulk_edit_applied: {
    count_bucket: CountBucket
    action: BulkAction
    fields_changed?: TuneField[]
    archived?: boolean
  }
  search_performed: { result_count_bucket: CountBucket; created_tune: boolean }
  catalog_filtered: { filter: Filter }
  catalog_sorted: { sort: Sort }
  lyrics_opened: { tune_id: string }
  list_created: { list_id: string; count_bucket: CountBucket }
  list_renamed: { list_id: string }
  list_deleted: { list_id: string; count_bucket: CountBucket }
  list_reordered: { list_id: string; source?: Source }
  tunes_added_to_list: { list_id: string; count_bucket: CountBucket }
  tunes_removed_from_list: { list_id: string; count_bucket: CountBucket; source?: Source }
  import_started: { entry: ImportEntry }
  import_source_chosen: { import_source: ImportSource }
  import_read_failed: { import_source: ImportSource; reason: ImportReadFailure }
  ai_reading_answered: { kind: AIReadingKind; allowed: boolean }
  import_reviewed: {
    import_source: ImportSource
    reader: ImportReader
    count_bucket: CountBucket
    duplicate_bucket: CountBucket
    has_warnings: boolean
  }
  import_completed: {
    import_source: ImportSource
    reader: ImportReader
    count_bucket: CountBucket
    merged_bucket: CountBucket
    skipped_bucket: CountBucket
    list: ImportList
  }
  recording_started: { source: Source }
  recording_page_opened: { recording_id: string; layout: RecordingPageLayout; source: Source }
  recording_saved: {
    duration_bucket: DurationBucket
    filed: boolean
    recording_id: string
    tune_id?: string
  }
  recording_limit_reached: Empty
  recording_discarded: { duration_bucket: DurationBucket }
  audio_imported: { count_bucket: CountBucket; format: AudioFormat; via: AudioImportVia }
  archive_recording_saved: {
    source_archive: ArchiveSource
    recording_id: string
    tune_id: string
  }
  recording_filed: { from: FiledFrom; origin: Origin; recording_id: string; tune_id: string }
  recording_unfiled: { origin: Origin; recording_id: string }
  recording_renamed: { origin: Origin; recording_id: string }
  recording_details_edited: {
    fields_changed: RecordingField[]
    origin: Origin
    recording_id: string
  }
  name_renamed: { scope: NameRenameScope; field: NameField }
  recording_location_set: { method: LocationMethod; recording_id: string; replaced: boolean }
  recording_location_cleared: { recording_id: string }
  saved_location_created: { method: SavedLocationMethod }
  saved_location_renamed: Empty
  saved_location_deleted: Empty
  saved_location_recordings_moved: Empty
  location_opened_in_maps: Empty
  recordings_place_opened: { recordings_count: CountBucket }
  recording_deleted: { origin: Origin; recording_id: string }
  recording_trimmed: { recording_id: string }
  recording_split: { recording_id: string; piece_count: CountBucket; over_limit: boolean }
  link_added: { service: Service; via: LinkVia; link_id: string; tune_id: string }
  link_removed: { service: Service; link_id: string }
  link_opened_externally: { service: Service; link_id: string }
  find_recordings_used: { service: Service; result_count_bucket?: CountBucket }
  playback_ended: {
    source: Source
    queue: Queue
    trigger: Trigger
    kind: Kind
    service?: Service
    listened_bucket?: ListenedBucket
    completed?: boolean
    ended_by: EndedBy
    system_controlled: boolean
    tune_id?: string
    recording_id?: string
    link_id?: string
    list_id?: string
  }
  playlist_started: {
    shuffle: boolean
    repeat: Repeat
    count_bucket: CountBucket
    list_id: string
  }
  player_opened: { presentation: Presentation; queue: Queue; source: Source }
  up_next_opened: { queue: Queue }
  playlist_ended: { ended_by: QueueEnd; count_bucket: CountBucket; list_id: string }
  shuffle_changed: { shuffle: boolean; queue: Queue }
  repeat_changed: { repeat: Repeat; queue: Queue }
  practice_ended: {
    source: Source
    duration_bucket: DurationBucket
    used_loops: boolean
    used_speed: boolean
    used_pitch: boolean
    used_isolate: boolean
    kind: Kind
    recording_id: string
    tune_id?: string
  }
  loop_set: { recording_id: string }
  speed_changed: { speed_bucket: SpeedBucket; recording_id: string }
  pitch_changed: { semitones: number; recording_id: string }
  isolate_changed: {
    effect: IsolateEffect
    uses_stereo: boolean
    uses_frequency: boolean
    recording_id: string
  }
  scan_added: { via: ScanVia; scan_id: string; tune_id: string }
  scan_viewed: { tune_id: string }
  scan_deleted: { scan_id: string; tune_id: string }
  scans_reordered: { tune_id: string }
  setting_changed: SettingChange
  usage_sharing_disabled: Empty
  storage_limit_reached: { storage_used: BytesBucket }
  premium_offer_shown: { reason: PremiumReason; action: PremiumAction }
  purchase_started: { period: PurchasePeriod; action: PremiumAction }
  purchase_completed: { period: PurchasePeriod; has_account?: boolean }
  purchase_failed: { period: PurchasePeriod; reason: PurchaseFailure }
  upload_failed: { failure_reason: FailureReason; origin: Origin }
  sync_failed: { failure_reason: FailureReason }
  device_storage_checked: {
    storage_persisted: boolean
    recordings_waiting: CountBucket
    storage_free: BytesBucket
  }
  export_completed: { format: ExportFormat }
  export_failed: { format: ExportFormat; failure_reason: FailureReason }
  recording_exported: {
    method: RecordingExportMethod
    count_bucket: CountBucket
    fetched_bucket: CountBucket
    skipped_bucket: CountBucket
  }
  microphone_denied: { source: Source }
  walkthrough_page_viewed: { page: WalkthroughPageName }
  walkthrough_skipped: { page: WalkthroughPageName }
  tip_shown: { tip: TipName }
  tip_closed: { tip: TipName }
}

export type EventName = keyof EventProps

/** An event as sent, its name and properties together, so a check on the name narrows the properties. */
export type SentEvent = { [N in EventName]: [name: N, props: EventProps[N]] }[EventName]

/** The person properties the web sets. `signed_up_at` goes to `identify` on its own. */
export interface PersonProperties {
  catalog_size?: CountBucket
  storage_used?: BytesBucket
  fields_used?: TuneField[]
  setting_instruments?: Instrument[]
  setting_audio_quality?: AudioQuality
  setting_search_providers?: Service[]
  setting_play_first?: PlayFirst
  setting_appearance?: Appearance
  setting_text_size?: number
  setting_tuner_a4_hz?: number
  setting_download_all?: boolean
  setting_new_tune_status?: TuneStatus
  setting_new_tune_genre_set?: boolean
  setting_read_lists_with_ai?: boolean
  test_account?: boolean
}
