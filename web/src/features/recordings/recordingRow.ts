import { RECORDING_ORIGINS, TOMBSTONE_URL } from '../../api/vocabulary'
import type { StorageUsage } from '../../db/meta'
import { isNotUploaded } from '../../db/recordings'
import {
  addedDateLabel,
  addedDay,
  failedTriesLabel,
  fileStateLabel,
  formatBytes,
  formatDuration,
  knownRecordedDate,
  recordingDateLabel,
} from '../../text/format'
import { mustSplitToUpload } from '../../domain/recordingLimits'
import { providerLabel } from '../links/display'
import type { RecordingSort } from './arrangeRecordings'
import { OVER_FREE_LIMIT, WAITS_FOR_ROOM } from './recordingCopy'
import { recordingLabel } from './recordingMatch'
import {
  ALL_RECORDINGS,
  DELETE_RECORDINGS_SYNCED_NOTE,
  DELETE_RECORDINGS_UNSYNCED_NOTE,
  deleteRecordingsTitle,
  heldRecordingsLine,
  MY_RECORDINGS,
} from './recordingsCopy'
import type { RecordingView } from './useRecordings'
import type { OriginChoice } from './useRecordingsOrigin'

export const DELETE_UNSYNCED_NOTE = 'It has not been uploaded, so this cannot be undone.'
export const DELETE_SYNCED_NOTE = 'It is removed from every device.'

/** What a delete costs: a recording the server has never seen is only ever on this device. */
export function deleteRecordingMessage(view: RecordingView): string {
  return isOnlyOnThisDevice(view) ? DELETE_UNSYNCED_NOTE : DELETE_SYNCED_NOTE
}

function isOnlyOnThisDevice(view: RecordingView): boolean {
  return view.recording.state === 'pending_upload' && isNotUploaded(view.file)
}

/**
 * The bulk delete's question: its cost, then the `held` split parents the delete leaves. One
 * recording reads as the single delete does.
 */
export function bulkDeleteQuestion(
  views: readonly RecordingView[],
  held: number,
): {
  title: string
  message: string
} {
  const note =
    views.length === 1
      ? deleteRecordingMessage(views[0]!)
      : views.some(isOnlyOnThisDevice)
        ? DELETE_RECORDINGS_UNSYNCED_NOTE
        : DELETE_RECORDINGS_SYNCED_NOTE
  return {
    title: deleteRecordingsTitle(views.length),
    message: held > 0 ? `${note} ${heldRecordingsLine(held)}` : note,
  }
}

/**
 * A recording's title: its own label, then its tune's, then when it was played, else when it
 * was added. A list that already heads the recording's group with the tune skips the tune and
 * goes straight to the date, so a row never repeats the heading above it.
 */
export function recordingTitle(
  view: RecordingView,
  { tuneNamedAbove = false }: { tuneNamedAbove?: boolean } = {},
): string {
  const date = knownRecordedDate(view.recording) ?? addedDay(view.recording.added_at)
  const dated = `Recording, ${date}`
  return recordingLabel(view) || (tuneNamedAbove ? dated : (view.tuneTitle ?? dated))
}

/** True when `recordingTitle` falls through to the date, which the meta line then leaves out. */
export function titleIsDate(
  view: RecordingView,
  { tuneNamedAbove = false }: { tuneNamedAbove?: boolean } = {},
): boolean {
  return recordingLabel(view) === '' && (tuneNamedAbove || view.tuneTitle == null)
}

/** The site an imported recording came from; null for one made here. */
export function originLabel(origin: string): string | null {
  return origin === 'own' ? null : providerLabel({ provider: origin })
}

/** The words a Recordings source choice shows as: All, Mine, or the import site. */
export function sourceLabel(choice: OriginChoice): string {
  return choice === 'all' ? ALL_RECORDINGS : (originLabel(choice) ?? MY_RECORDINGS)
}

/** Only a page, never a script or a local scheme, may be opened from a stored URL. */
export function isWebUrl(value: string): boolean {
  try {
    const { protocol } = new URL(value)
    return protocol === 'http:' || protocol === 'https:'
  } catch {
    return false
  }
}

/**
 * The site an imported recording came from and its page there, when that page can be opened. A
 * delete writes `TOMBSTONE_URL` over the page, and a recording brought back keeps it, as do the
 * pieces split from it, until an edit replaces it.
 */
export function originLink(recording: {
  origin: string
  origin_url?: string | null
}): { site: string; url: string } | null {
  const site = originLabel(recording.origin)
  const url = recording.origin_url
  return site && url && url !== TOMBSTONE_URL && isWebUrl(url) ? { site, url } : null
}

/** Vocabulary order; an origin the client predates sorts last. */
export function sortOrigins(origins: readonly string[]): string[] {
  const rank = (origin: string) => {
    const at = (RECORDING_ORIGINS as readonly string[]).indexOf(origin)
    return at === -1 ? RECORDING_ORIGINS.length : at
  }
  return origins.toSorted((a, b) => rank(a) - rank(b) || a.localeCompare(b))
}

/**
 * The meta parts in order, already worded; the row joins them with " · ". Under Date added the
 * date is when the recording was added; under every other sort it is when it was played. A
 * `localOnly` recording, held on this device until there is room or the account is Premium, says
 * so in place of its status. A `heldBack` recording, which the plan does not play, says so after
 * its length.
 */
export function recordingMeta(
  view: RecordingView,
  storage: StorageUsage | null,
  {
    dateInTitle = false,
    sort,
    localOnly = false,
    heldBack = false,
    splits,
  }: {
    dateInTitle?: boolean
    sort?: RecordingSort
    localOnly?: boolean
    heldBack?: boolean
    /** Whether the plan splits recordings. */
    splits: boolean
  },
): string[] {
  const { recording, file } = view
  const status = fileStateLabel(recording, file, storage, splits)
  const held = heldBack ? OVER_FREE_LIMIT : null
  if (localOnly) {
    return [
      formatDuration(recording.duration_ms ?? file?.local_duration_ms),
      held,
      // Room never sends a recording too long to upload.
      mustSplitToUpload(recording, file, storage) ? status : WAITS_FOR_ROOM,
    ].filter((part): part is string => Boolean(part))
  }
  const duration = formatDuration(recording.duration_ms ?? file?.local_duration_ms)
  const attempts = file?.upload_attempts ?? 0
  const waiting = file?.local_state === 'captured' || file?.local_state === 'uploading'
  const tries = waiting && attempts > 0 ? failedTriesLabel(attempts) : null
  const blockedQuota = file?.local_state === 'blocked_quota'
  const storageLabel =
    blockedQuota && storage
      ? `${formatBytes(storage.used_bytes)} of ${formatBytes(storage.quota_bytes)} used`
      : null
  // The title's date is the recorded one when known, so under Date added it differs and stays.
  const titleShowsSameDate =
    dateInTitle && (sort !== 'added' || knownRecordedDate(recording) === null)
  // A recording that needs nothing from the musician shows a date instead of a status, unless
  // its title already says the same.
  const date = titleShowsSameDate
    ? null
    : sort === 'added'
      ? addedDateLabel(recording.added_at)
      : recordingDateLabel(recording)
  return [duration, held, status || date, tries, storageLabel].filter((part): part is string =>
    Boolean(part),
  )
}

export type RowControl = 'play' | 'close' | 'download' | 'downloading' | 'none'

/**
 * Which control a recording row shows: close beats play for a loaded item even after its blob
 * is gone, play needs the blob held here, download and its progress belong to the server's copy.
 */
export function rowControl(
  view: RecordingView,
  args: { loaded: boolean; downloading: boolean },
): RowControl {
  if (args.loaded) return 'close'
  if (view.file?.blob) return 'play'
  // A stale downloading file state means nothing once the server no longer has a ready copy
  // to fetch, so it stops short of the spinner and falls back to none, freeing Retry to show.
  if (view.recording.state !== 'ready') return 'none'
  return args.downloading ? 'downloading' : 'download'
}

/** Which retry a stuck row needs, or null when it is not stuck. */
export function retryKind(view: RecordingView): 'upload' | 'transcode' | null {
  const { recording, file } = view
  const attempts = file?.upload_attempts ?? 0
  // A refused upload waits for the musician. One the loop keeps failing to send still retries on
  // its backoff, and Retry lets the musician try again now.
  const uploadStuck =
    file?.local_state === 'failed_upload' || (file?.local_state === 'captured' && attempts > 0)
  if (uploadStuck) return 'upload'
  if (recording.state === 'failed') return 'transcode'
  return null
}
