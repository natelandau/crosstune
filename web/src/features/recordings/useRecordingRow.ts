import { useLiveQuery } from 'dexie-react-hooks'
import { canSplit } from '../../billing/plan'
import { usePlanOrUnknown } from '../../billing/usePlan'
import { useDb } from '../../db/DbProvider'
import { getLocalOnlyRows, type StorageUsage } from '../../db/meta'
import { OFFLINE } from '../../sync/labels'
import { useOnline } from '../../sync/SyncProvider'
import { usePremiumSheet, type PremiumEntry } from '../plan/PremiumSheetProvider'
import { TUNE_ROW_ORIGIN, type PlayOrigin } from '../player/playLog'
import { useOpenRecordingPage } from '../player/recordingPageOpener'
import { useRecordingHeldBack } from '../player/useRecordingHeldBack'
import { isPlaying, usePlayer } from '../player/usePlayer'
import { DOWNLOAD_FAILED, formatDuration } from '../../text/format'
import type { Source } from '../../usage/events'
import type { RecordingSort } from './arrangeRecordings'
import { OVER_FREE_LIMIT } from './recordingCopy'
import {
  originLink,
  recordingMeta,
  recordingTitle,
  retryKind,
  rowControl,
  titleIsDate,
  type RowControl,
} from './recordingRow'
import { useDownload } from './useDownload'
import type { RecordingView } from './useRecordings'

export interface RecordingRowData {
  title: string
  /** The second line's parts, already worded, for the row to join with middle dots. */
  meta: string[]
  control: RowControl
  /** True while this recording is the player's loaded item. */
  loaded: boolean
  /** A download offered while offline: the slot keeps its press and dims, and says Offline. */
  offlineDownload: boolean
  /** A recording the plan does not play that has something to play: the row dims. */
  disabled: boolean
  /** The plan does not play the recording, whether or not this device holds its audio. */
  locked: boolean
  /** What a press on the row's action slot does; undefined when the slot holds no control. */
  slot: (() => void) | undefined
  /** The row's own tap: the recording's page, or the Plan sheet for one the plan does not play. */
  open: () => void
  retry: 'upload' | 'transcode' | null
  /** A failed download, unless the caller's own error line speaks first. */
  error: string | null
  /** The site an imported recording came from and its page there. */
  origin: { site: string; url: string } | null
}

/**
 * The recordings and scans the server refused for the plan, read once by a list for its rows
 * rather than by each row.
 */
export function useLocalOnlyRows(): ReadonlySet<string> | undefined {
  const db = useDb()
  return useLiveQuery(() => getLocalOnlyRows(db), [db])
}

/**
 * What one recording row shows and does, for every app's row: its slot plays what this device
 * holds, fetches what it does not, and says which retry a stuck recording needs.
 */
export function useRecordingRow(
  view: RecordingView,
  {
    tuneNamedAbove = false,
    sort,
    error,
    origin: playOrigin = TUNE_ROW_ORIGIN,
    premiumFrom = 'recording_row',
    pageSource = 'tune',
    storage = null,
    localOnlyRows,
  }: {
    tuneNamedAbove?: boolean
    sort?: RecordingSort
    /** The caller's own refusal for this row, such as a stuck upload's. */
    error?: string | null
    /** Where a play from this row counts as asked for. */
    origin?: PlayOrigin
    /** Where a press on a row the plan does not play, or on its play, counts as opening the Plan
     * sheet from. */
    premiumFrom?: PremiumEntry
    /** Where the recording's page counts as opened from. */
    pageSource?: Source
    /** The server's storage report, which the meta line reads for a file not yet uploaded. */
    storage?: StorageUsage | null
    /** `useLocalOnlyRows`, read by the list; a caller that shows no meta line leaves it out. */
    localOnlyRows?: ReadonlySet<string>
  } = {},
): RecordingRowData {
  const { recording, file } = view
  const player = usePlayer()
  const premium = usePremiumSheet()
  const online = useOnline()
  const openPage = useOpenRecordingPage()
  const { fetch, download } = useDownload(recording.id)
  const title = recordingTitle(view, { tuneNamedAbove })
  const item = { kind: 'recording' as const, id: recording.id }
  const loaded = isPlaying(player, item)
  // A download is never gated by the plan.
  const plays = !useRecordingHeldBack()(recording.id)
  // A row stays local-only until the next push, but a plan with no limit sends the recording on it.
  const plan = usePlanOrUnknown()
  const localOnly = plan.recordingLimit !== null && (localOnlyRows?.has(recording.id) ?? false)
  const control = rowControl(view, {
    loaded,
    downloading: fetch === 'fetching' || file?.local_state === 'downloading',
  })
  const offlineDownload = control === 'download' && !online
  // A download control is only ever offered for a ready recording that is not local-only, so the
  // ordinary meta parts (tries, storage) never apply here; Offline takes the status word's place, the
  // way every other state does, rather than riding along as a suffix on the control's name.
  const meta = offlineDownload
    ? [
        formatDuration(recording.duration_ms ?? file?.local_duration_ms),
        plays ? null : OVER_FREE_LIMIT,
        OFFLINE,
      ].filter((part): part is string => Boolean(part))
    : recordingMeta(view, storage, {
        dateInTitle: titleIsDate(view, { tuneNamedAbove }),
        sort,
        localOnly,
        heldBack: !plays,
        splits: canSplit(plan),
      })

  const subject = { recordingId: recording.id }
  const open = plays
    ? () => openPage?.(recording.id, { tuneId: view.tuneId, source: pageSource })
    : () => premium.open('recordings', premiumFrom, subject)

  const slot =
    control === 'close'
      ? () => player.close()
      : control === 'play'
        ? plays
          ? () => player.play(item, { origin: playOrigin })
          : open
        : control === 'download'
          ? // Refused rather than disabled while offline, so the control keeps its press and
            // its name; Offline in the meta line says why.
            () => {
              if (online) download()
            }
          : undefined

  return {
    title,
    meta,
    control,
    loaded,
    offlineDownload,
    locked: !plays,
    disabled: !plays && control === 'play',
    slot,
    open,
    retry: retryKind(view),
    error: error ?? (fetch === 'failed' ? DOWNLOAD_FAILED : null),
    origin: originLink(recording),
  }
}
