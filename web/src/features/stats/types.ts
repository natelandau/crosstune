// Keys are snake_case so the shared fixtures in fixtures/stats read the same in Swift. Each row
// type names only the fields stats reads, so a full local or wire row satisfies it.

export interface StatsTune {
  id: string
  title: string
  key?: string | null
  /** One per part; the first is the tune's mode. */
  modes: readonly string[]
  tune_type?: string | null
  genre?: string | null
  time_signature?: string | null
  /** Absent or null reads as no composers, as a row written before name lists does. */
  composer_names?: readonly string[] | null
  tunings?: unknown
  deleted_at?: string | null
}

export interface StatsUserTune {
  id: string
  tune_id: string
  status: string
  /** Absent or null reads as no names, as a row written before name lists does. */
  learned_from_names?: readonly string[] | null
  /** A plain `YYYY-MM-DD`, not an instant. */
  learned_on?: string | null
  archived_at?: string | null
  created_at: string
  deleted_at?: string | null
}

export interface StatsRecording {
  id: string
  tune_id?: string | null
  recorded_at: string
  duration_ms?: number | null
  trim_start_ms: number
  trim_end_ms?: number | null
  deleted_at?: string | null
  /** Who played, as stored. Absent or null reads as no one, as a row written before name lists does. */
  player_names?: readonly string[] | null
  place_id?: string | null
  place_name?: string | null
  place_lat?: number | null
  place_lon?: number | null
}

export interface StatsRow {
  id: string
  deleted_at?: string | null
}

export interface StatsScan {
  id: string
  tune_id: string
  deleted_at?: string | null
}

export interface StatsScanView {
  id: string
  started_at: string
}

export interface StatsPlayEvent {
  id: string
  started_at: string
  listened_ms: number
  tune_id?: string | null
  recording_id?: string | null
  link_id?: string | null
  /** False for a link play, whose listening time the app cannot see. */
  timed?: boolean | null
  /** The link's provider, such as `youtube`. */
  service?: string | null
  opened_externally?: boolean | null
  skipped?: boolean | null
  /** True when the player started this play by repeating the one before. */
  repeated?: boolean | null
  /** Where the play started: `row`, `list`, `dock`, `recording_screen`, or `tune`. */
  context?: string | null
}

export interface StatsPracticeSession {
  id: string
  started_at: string
  duration_ms: number
  tune_id?: string | null
  recording_id?: string | null
  loop_ids?: readonly string[] | null
  speed_percent?: number | null
  pitch_cents?: number | null
  /** As stored, so it may name an effect from a newer server. */
  isolate?: string | null
}

export interface StatsRecordingLoop {
  id: string
  recording_id: string
  label?: string | null
  start_ms: number
  end_ms: number
  deleted_at?: string | null
}

export interface StatsStatusChange {
  id: string
  user_tune_id?: string | null
  from_status?: string | null
  to_status?: string | null
  changed_at: string
}

export interface StatsPlace {
  id: string
  name: string
  lat?: number | null
  lon?: number | null
  deleted_at?: string | null
}

export interface StatsInput {
  /** The device's local date, `YYYY-MM-DD`. */
  today: string
  /** An IANA zone; every instant is read as a local date in it. */
  time_zone: string
  /** The instruments the musician plays, in the order their tunings show. */
  instruments: readonly string[]
  tunes: readonly StatsTune[]
  user_tunes: readonly StatsUserTune[]
  recordings: readonly StatsRecording[]
  recording_links: readonly StatsRow[]
  lists: readonly StatsRow[]
  scans: readonly StatsScan[]
  scan_views: readonly StatsScanView[]
  play_events: readonly StatsPlayEvent[]
  practice_sessions: readonly StatsPracticeSession[]
  status_changes: readonly StatsStatusChange[]
  places: readonly StatsPlace[]
  /** Absent reads as empty. */
  recording_loops?: readonly StatsRecordingLoop[]
}

export interface Counts {
  known: number
  learning: number
  want_to_learn: number
  tunes: number
  archived: number
  lists: number
  recordings: number
  links: number
  /** Live scans on live, non-archived tunes. */
  scans: number
  /** The distinct tunes holding the counted scans. */
  scan_tunes: number
  /** The trimmed length of every live recording. */
  recorded_ms: number
}

export interface Equivalence {
  id: string
  n: number
  tune_id?: string
}

export type Level = 0 | 1 | 2 | 3 | 4

export type OnThisDayKind =
  'first_tune' | 'first_recording' | 'tune_added' | 'recording' | 'learned'

export interface OnThisDay {
  kind: OnThisDayKind
  /** A tune ID for a tune line, a recording ID for a recording line. */
  id: string
  years: number
}

export interface Value {
  value: string
  count: number
}

export interface KeyRow {
  key: string
  count: number
  modes: Value[]
}

export interface Breakdowns {
  key: KeyRow[]
  tune_type: Value[]
  genre: Value[]
  time_signature: Value[]
  composer: Value[]
  learned_from: Value[]
  tunings: { instrument: string; values: Value[] }[]
}

export type RarityAttribute = 'key_mode' | 'time_signature' | 'tuning' | 'tune_type' | 'genre'

export interface Rarity {
  attribute: RarityAttribute
  value: string
  instrument?: string
  tune_id: string
}

/** The stats that read the same in every period. */
export interface Stats {
  counts: Counts
  breakdowns: Breakdowns
}

export type Period = { kind: 'year'; year: number } | { kind: 'all_time' }

export type Measure = 'tunes_added' | 'tunes_learned' | 'recordings' | 'time_playing'

export interface MeasureValues {
  tunes_added: number
  tunes_learned: number
  recordings: number
  /** Null when the span ends before the oldest play event or practice session. */
  time_playing_ms: number | null
}

/** A value is null when that span comes before the measure's first year. */
export type PreviousValues = { [K in keyof MeasureValues]: number | null }

export interface SeriesPoint {
  /** `YYYY-MM` for a month, `YYYY` for a year. */
  label: string
  values: MeasureValues
}

export interface StatsOverview {
  /** Every year with data, oldest first; always holds the current year. */
  years: number[]
  /** The `YYYY-MM` of the oldest item, or null with no data. */
  first_month: string | null
  /** The local date of the oldest play event or practice session. */
  tracking_start: string | null
  uses_learning: boolean
}

export interface ActivityDay {
  /** `YYYY-MM-DD`. */
  date: string
  /** Play events of a recording, plus sessions, by the date they started. */
  playing_ms: number
  recordings: number
  tunes_added: number
  /** Changes from one status to another; the status a tune was created with is not one. */
  status_changes: number
  scan_views: number
  /** `playing_ms` plus the trimmed length of the recordings made that day. */
  weight_ms: number
  level: Level
}

export interface Activity {
  /** At least 7 active days in the range. */
  visible: boolean
  start: string
  end: string
  active_days: number
  /** Only the active days, oldest first; the page fills in the empty days from start to end. */
  days: ActivityDay[]
}

export type PartOfDay = 'morning' | 'afternoon' | 'evening' | 'night'

export interface BusiestTime {
  /** 0 for Monday through 6 for Sunday. */
  weekday: number
  part: PartOfDay
}

export interface TunePlayingTime {
  tune_id: string
  ms: number
}

/** A name read from recordings' players, and how many recordings name it. */
export interface PlayerCount {
  name: string
  count: number
}

/** The recordings made at one place, pinned at the mean of their coordinates. */
export interface RecordingPlace {
  /** `id:<place_id>`, `name:<folded name>`, or `at:<lat>,<lon>` in thousandths of a degree. */
  key: string
  /** Null for a place known only by its coordinates. */
  name: string | null
  lat: number
  lon: number
  count: number
}

export type Highlight =
  | {
      kind: 'busiest_day'
      date: string
      playing_ms: number
      /** Counted as `ActivityDay` counts them, since the day can fall outside the activity range. */
      recordings: number
      tunes_added: number
      /** Whether the day's year shows Activity, so selecting the day lands on a day shown. */
      selectable: boolean
    }
  | { kind: 'on_repeat'; tune_id: string; plays: number }
  | { kind: 'speed_gain'; tune_id: string; from_percent: number; to_percent: number }
  | ({ kind: 'most_looped' } & LoopRow)
  | { kind: 'longest_recording'; recording_id: string; length_ms: number }
  | { kind: 'most_recorded'; tune_id: string; count: number }
  | { kind: 'recorded'; total_ms: number; equivalence: Equivalence | null }
  | { kind: 'rarity'; rarity: Rarity }
  | { kind: 'on_this_day'; line: OnThisDay }

export interface PeriodStats {
  period: Period
  totals: MeasureValues
  /** Null in All time. */
  previous: PreviousValues | null
  series: SeriesPoint[]
  previous_series: SeriesPoint[]
  /** A year's days, or in All time the last 12 months. */
  activity: Activity
  /**
   * 7 rows, Monday first, of 24 local hours, in ms. Null under 7 active days in the period,
   * when the period ends before tracking started, or when every cell is 0.
   */
  hours: number[][] | null
  /** Null when `hours` is null. */
  busiest_time: BusiestTime | null
  /** The top five tunes by time playing, empty before tracking started. */
  most_played: TunePlayingTime[]
  /** The top five names on the period's recordings. */
  players: PlayerCount[]
  /** Every place of the period's recordings that has coordinates. */
  places: RecordingPlace[]
  /** At most six, in a fixed order of kinds. */
  highlights: Highlight[]
}

export interface TunePlayCount {
  tune_id: string
  plays: number
}

export interface SpeedRow {
  tune_id: string
  /** The speed of the tune's first play below full speed in the period. */
  first_percent: number
  /** The speed of the tune's latest play in the period that has one, at most 100. */
  latest_percent: number
}

export interface SpeedStats {
  /** The rows whose latest play is at full speed. */
  reached_full: number
  /** Every row: each tune played below full speed in the period. */
  below_full: number
  rows: SpeedRow[]
}

export interface LoopRow {
  loop_id: string
  /** Null when the loop's recording is not in the stats or its tune is not counted. */
  tune_id: string | null
  label: string | null
  start_ms: number
  end_ms: number
  /** The whole time of every session in the period that played the loop. */
  ms: number
}

export interface LoopStats {
  /** Each session that played a counted loop, counted once. */
  total_ms: number
  loop_count: number
  rows: LoopRow[]
}

export interface KeyTimeRow {
  /** The key's most common spelling in the catalog. */
  key: string
  ms: number
  /** The part of `ms` that a pitch shift moved into this key. */
  shifted_ms: number
}

export interface KeyStats {
  /** Every key row, before the rows are capped. */
  key_count: number
  /** The rows reached only by a pitch shift. */
  shifted_only: number
  rows: KeyTimeRow[]
}

export interface IsolateRow {
  tune_id: string
  sessions: number
}

export interface IsolateStats {
  sessions: number
  solo: number
  mute: number
  rows: IsolateRow[]
}

export interface ServicePlayCount {
  service: string
  plays: number
}

export interface LinkStats {
  plays: number
  opened_externally: number
  rows: ServicePlayCount[]
}

export interface SkippedRow {
  tune_id: string
  skipped: number
  /** Every play of the tune started from a list, skipped or not. */
  plays: number
}

export interface SkippedStats {
  skipped: number
  rows: SkippedRow[]
}

/** How the musician used the player in one period. A tile is null when it does not show. */
export interface PlayStats {
  /** The top five tunes by plays. */
  most_played_by_plays: TunePlayCount[]
  speed: SpeedStats | null
  loops: LoopStats | null
  keys: KeyStats | null
  isolate: IsolateStats | null
  links: LinkStats | null
  skipped: SkippedStats | null
}
