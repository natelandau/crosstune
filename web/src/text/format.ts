import type { RecordingPrecision } from '../api/vocabulary'
import type { LocalFileState } from '../db/recordings'
import { isRecordingPrecision } from '../db/types'
import { mustSplitToUpload, type UploadLimits } from '../domain/recordingLimits'

export const DOWNLOAD_FAILED = "Couldn't download"
export const DOWNLOADING = 'Downloading'
export const MUST_SPLIT = 'Too long to upload. Split it into shorter recordings.'
/** A recording too long to upload on a free plan, which cannot be split. */
export const MUST_SPLIT_FREE = 'Too long to upload. It stays on this device, and you can export it.'
export const NOT_AVAILABLE = 'Not available'
export const PROCESS_FAILED = "Couldn't process"
/** A capture under way, the name of the Recording settings category, and a recording page's landmark. */
export const RECORDING = 'Recording'
export const SPLIT_FAILED = 'The piece could not be split.'
export const STORAGE_FULL = 'Storage full'
export const UPLOAD_FAILED = 'Upload failed'
export const WAITING_TO_UPLOAD = 'Waiting to upload'

export function formatDuration(ms: number | null | undefined): string {
  if (ms === null || ms === undefined) return ''
  const total = Math.round(ms / 1000)
  const minutes = Math.floor(total / 60)
  const seconds = total % 60
  return `${minutes}:${String(seconds).padStart(2, '0')}`
}

const TAKEN_AT = new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short' })
const ADDED_ON = new Intl.DateTimeFormat(undefined, { dateStyle: 'medium' })
const TAKEN_TIME = new Intl.DateTimeFormat(undefined, { timeStyle: 'short' })

// A partial date is stored as UTC midnight at the start of its period, so it is read in UTC:
// read locally west of UTC, 1937 would read as 1936.
const PARTIAL: Record<Exclude<RecordingPrecision, 'time'>, Intl.DateTimeFormat> = {
  year: new Intl.DateTimeFormat(undefined, { year: 'numeric', timeZone: 'UTC' }),
  month: new Intl.DateTimeFormat(undefined, { month: 'short', year: 'numeric', timeZone: 'UTC' }),
  day: new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeZone: 'UTC' }),
}

/** When the music was played, worded only as far as its precision knows. */
export function recordedDateLabel(recordedAt: string, precision: RecordingPrecision): string {
  const date = new Date(recordedAt)
  return precision === 'time' ? TAKEN_AT.format(date) : PARTIAL[precision].format(date)
}

/** The time of day a recording was made, in local time like the rest of an exact date. */
export function recordedTime(recordedAt: string): string {
  return TAKEN_TIME.format(new Date(recordedAt))
}

/** The day a recording was added, in local time since `added_at` is an exact instant. */
export function addedDay(addedAt: string): string {
  return ADDED_ON.format(new Date(addedAt))
}

export function addedDateLabel(addedAt: string): string {
  return `Added ${addedDay(addedAt)}`
}

interface DatedRow {
  added_at: string
  recorded_at: string | null
  recorded_precision: string | null
}

/** The recorded date, or null when it is unknown or its precision is one this client predates. */
export function knownRecordedDate(row: DatedRow): string | null {
  return row.recorded_at && isRecordingPrecision(row.recorded_precision)
    ? recordedDateLabel(row.recorded_at, row.recorded_precision)
    : null
}

/** The recorded date when known, else when the recording was added. */
export function recordingDateLabel(row: DatedRow): string {
  return knownRecordedDate(row) ?? addedDateLabel(row.added_at)
}

/** `m:ss.t`, for placing a trim handle to the tenth of a second. */
export function formatPreciseDuration(ms: number): string {
  const tenths = Math.round(ms / 100)
  const minutes = Math.floor(tenths / 600)
  const seconds = Math.floor((tenths % 600) / 10)
  return `${minutes}:${String(seconds).padStart(2, '0')}.${tenths % 10}`
}

/** Joins a number to its unit, so a line never breaks between the two. */
export const UNIT_SPACE = '\u00A0'

/** A size in decimal units. `roundUp` is for an amount the person must free, which must never
 * read as less than is needed. */
export function formatBytes(bytes: number, { roundUp = false } = {}): string {
  if (bytes < 1000) return `${bytes}${UNIT_SPACE}B`
  const kilobytes = (roundUp ? Math.ceil : Math.round)(bytes / 1000)
  // Rounding up just under a unit boundary reaches 1000, which reads as the next unit.
  if (bytes < 1_000_000 && !(roundUp && kilobytes >= 1000)) return `${kilobytes}${UNIT_SPACE}KB`
  // Otherwise truncates, so a shown size never overstates what is actually there.
  const round = roundUp ? Math.ceil : Math.floor
  const tenths = (divisor: number) => round((bytes / divisor) * 10) / 10
  const [divisor, unit] =
    bytes < 1_000_000_000 && tenths(1_000_000) < 1000 ? [1_000_000, 'MB'] : [1_000_000_000, 'GB']
  const value = tenths(divisor).toFixed(1).replace(/\.0$/, '')
  return `${value}${UNIT_SPACE}${unit}`
}

const MINUTE_SECONDS = 60
const HOUR_SECONDS = 3_600

/**
 * A wait in the largest whole unit that fits, rounded up so a retry never comes early: "45
 * seconds", "3 minutes", "11 hours". A wait under a second reads as one, since "0 seconds"
 * invites an instant retry.
 */
export function waitLabel(seconds: number): string {
  const wait = Math.max(1, Math.ceil(seconds))
  const minutes = Math.ceil(wait / MINUTE_SECONDS)
  const [count, unit] =
    wait < MINUTE_SECONDS
      ? [wait, 'second']
      : minutes < 60
        ? [minutes, 'minute']
        : [Math.ceil(wait / HOUR_SECONDS), 'hour']
  return `${count} ${unit}${count === 1 ? '' : 's'}`
}

/** How many uploads of a waiting recording have failed so far. */
export function failedTriesLabel(count: number): string {
  return `${formatCount(count)} failed ${count === 1 ? 'try' : 'tries'}`
}

const LOCAL_LABELS: Partial<Record<LocalFileState, string>> = {
  capturing: RECORDING,
  captured: WAITING_TO_UPLOAD,
  uploading: 'Uploading',
  blocked_quota: STORAGE_FULL,
  failed_upload: UPLOAD_FAILED,
  downloading: DOWNLOADING,
}

const SERVER_LABELS: Record<string, string> = {
  uploaded: 'Processing',
  processing: 'Processing',
  failed: PROCESS_FAILED,
}

/** What to tell the user about a recording that is not simply playable. Empty when it is.
 * `limits` are the server's upload caps, or null when unknown. */
export function fileStateLabel(
  row: {
    state: string
    error: string | null
    source: string
    split_id?: string | null
    split_from_id?: string | null
  },
  file:
    { local_state: LocalFileState; local_duration_ms?: number | null; bytes?: number } | undefined,
  limits: UploadLimits | null,
  /** Whether the plan splits recordings, so the label never names a Split that is not offered. */
  splits: boolean,
): string {
  // An import row has no file to upload: until the server answers, it is already being fetched.
  if (row.source === 'import' && row.state === 'pending_upload') return 'Processing'
  if (mustSplitToUpload(row, file, limits)) return splits ? MUST_SPLIT : MUST_SPLIT_FREE
  const local = file ? LOCAL_LABELS[file.local_state] : undefined
  if (local !== undefined) return local
  if (row.split_from_id && row.state === 'failed') return SPLIT_FAILED
  return SERVER_LABELS[row.state] ?? ''
}

/** A number as every count is written: `1,204`. */
export function formatCount(n: number): string {
  return n.toLocaleString('en-US')
}

/** A number of recordings in running text: "3 recordings". */
export function countRecordings(n: number): string {
  return n === 1 ? '1 recording' : `${formatCount(n)} recordings`
}

/** A number of tunes in running text, such as a message or a row: "3 tunes". */
export function countTunes(n: number): string {
  return n === 1 ? '1 tune' : `${formatCount(n)} tunes`
}

/** A number of tunes inside a control label, which takes title case: "3 Tunes". */
export function countTunesTitleCase(n: number): string {
  return n === 1 ? '1 Tune' : `${formatCount(n)} Tunes`
}
