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
  composer?: string | null
  tunings?: unknown
  deleted_at?: string | null
}

export interface StatsUserTune {
  id: string
  tune_id: string
  status: string
  learned_from?: string | null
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
  /** Free text naming who played. */
  players?: string | null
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
}

export interface StatsPracticeSession {
  id: string
  started_at: string
  duration_ms: number
  tune_id?: string | null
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
}

export interface Recorded {
  count: number
  total_ms: number
}

export interface Equivalence {
  id: string
  n: number
  tune_id?: string
}

export interface Month {
  /** `YYYY-MM`. */
  month: string
  tunes_added: number
  recordings: number
}

export interface Months {
  last12: Month[]
  all_time: Month[]
  has_all_time: boolean
}

export type Level = 0 | 1 | 2 | 3 | 4

export interface Day {
  /** `YYYY-MM-DD`. */
  date: string
  music_ms: number
  plays: number
  practice_sessions: number
  scan_views: number
  tunes_added: number
  recordings: number
  status_changes: number
  level: Level
}

export interface Heatmap {
  visible: boolean
  /** The Sunday the first column starts on. */
  start: string
  days: Day[]
}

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

export interface Stats {
  counts: Counts
  recorded: Recorded
  equivalence: Equivalence | null
  months: Months
  heatmap: Heatmap
  on_this_day: OnThisDay[]
  breakdowns: Breakdowns
  rarities: Rarity[]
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
    }
  | { kind: 'longest_recording'; recording_id: string; length_ms: number }
  | { kind: 'most_recorded'; tune_id: string; count: number }
  | { kind: 'recorded'; total_ms: number; equivalence: Equivalence | null }
  | { kind: 'rarity'; rarity: Rarity }
  | { kind: 'on_this_day'; line: OnThisDay }

export interface PeriodStats {
  period: Period
  /** The first local date the period covers. */
  start: string
  /** The last local date the period covers; a current year ends today. */
  end: string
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
  /** Live recordings added in the period: count and trimmed total. */
  recorded: Recorded
  /** The existing rule, on the period's recorded total. */
  equivalence: Equivalence | null
  /** The top five names on the period's recordings. */
  players: PlayerCount[]
  /** Every place of the period's recordings that has coordinates. */
  places: RecordingPlace[]
  /** At most six, in a fixed order of kinds. */
  highlights: Highlight[]
}
