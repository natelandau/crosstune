import { useLiveQuery } from 'dexie-react-hooks'
import { AudioWaveform, CircleDot, Link, Search } from 'lucide-react'
import { useCallback, useMemo, useState } from 'react'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { serviceOf } from '../../usage/service'
import type { Source } from '../../usage/events'
import { removeLink } from '../../commands/links'
import { addRecordingFromLink, updateRecording } from '../../commands/recordings'
import { setPlaySource } from '../../commands/tunes'
import { PROVIDER_LABELS } from '../../constants'
import type { Provider } from '../../api/vocabulary'
import { useDb } from '../../db/DbProvider'
import type { LocalRecordingLink, LocalUserTune } from '../../db/types'
import { useOnline, useSyncEngine } from '../../sync/SyncProvider'
import type { MenuItem } from '../../ui/menuTypes'
import type { ConfirmQuestion } from '../../ui/confirmQuestion'
import { haptic } from '../../ui/feedback'
import { useToast } from '../../ui/Toast'
import { localTimeZone } from '../../text/localDate'
import type { PlayerItem } from '../../domain/playerItem'
import { displayTitle } from '../links/display'
import { exportReadiness } from '../recordings/export/readiness'
import { canShareSelection } from '../recordings/export/runRecordingExport'
import { useRecordingExport } from '../recordings/export/useRecordingExport'
import { useRecordingHeldBack } from '../player/useRecordingHeldBack'
import type { MediaRowActions } from './MediaRow'
import { SEARCH_NEEDS_CONNECTION, searchService } from '../links/findRecordingsCopy'
import {
  IMPORTABLE_PROVIDERS,
  openServiceSearch,
  prefillFor,
  searchesInApp,
  searchQuery,
} from '../links/serviceSearch'
import { PASTE_LINK } from '../links/pasteLinkCopy'
import { reportRecordingUnfiled } from '../recordings/reportRecordingFiled'
import { retryKind } from '../recordings/recordingRow'
import { useRecordingActionsWith } from '../recordings/useRecordingActionsWith'
import type { RecordingView } from '../recordings/useRecordings'
import { useSearchProviders } from '../settings/searchProviders'
import { useResetOnChange } from '../../ui/useResetOnChange'
import { LINK_RECORDING_ITEM } from './linkRecordingCopy'
import { LINK_COPIED, RECORD, removeRowQuestion, SEARCH_ONLINE } from './tuneMediaCopy'
import { tuneRowActions, type TuneRow } from './tuneRowMenu'
import { TUNE_NOT_FOUND } from '../../commands/messages'
import { useLastPlaceReport } from '../plan/useLastPlaceReport'
import { useRecordingLimitGate } from '../plan/useRecordingLimitGate'
import { useUserTune } from './useUserTune'
import { canShare, shareUnlessCancelled } from '../../platform/share'

export interface RecordingMediaRow {
  view: RecordingView
  pinned: boolean
  /** Remove takes the recording out of the tune and keeps it. Only the Recordings screen and
   * the recording's page delete one. */
  actions: MediaRowActions
  /** The file's upload refusal, when the row's retry is an upload. */
  error: string | null | undefined
}

export interface LinkMediaRow {
  link: LocalRecordingLink
  pinned: boolean
  actions: MediaRowActions
}

export interface TuneMediaData {
  /** The tune's live user row, undefined until read or once it is gone. */
  userTune: LocalUserTune | undefined
  recordingRows: RecordingMediaRow[]
  linkRows: LinkMediaRow[]
  /** True when there is neither a recording nor a link to list. */
  empty: boolean
  /** One line for every refusal a row action, a share, or a retry reports. */
  error: string | null
  setError: (message: string) => void
  /** True while a row action is in flight. */
  pending: boolean
  retry: (view: RecordingView, kind: 'upload' | 'transcode') => void
  /** The ways to add a recording: record, link one already made, paste a link, and find one. */
  addItems: MenuItem[]
  /** The last of those, also offered on its own by an empty Recordings section. */
  find: MenuItem
  /** What a search starts from, the tune's name and type; empty until read. */
  prefill: string | undefined
  /** The one chosen search service, or null when none or several are chosen. */
  only: Provider | null
  /** True while the Link Recording sheet is open. */
  linking: boolean
  setLinking: (open: boolean) => void
  /**
   * True once the Link Recording sheet closed, until the Recordings add button, or the start
   * card's Link Recording… button while the card shows, has taken focus.
   */
  focusAfterLinking: boolean
  focusedAfterLinking: () => void
  pasting: boolean
  setPasting: (open: boolean) => void
  finding: boolean
  setFinding: (open: boolean) => void
  /** True once the person removed the last row, until the start card has taken focus. */
  startCardTakesFocus: boolean
  startCardFocused: () => void
}

/**
 * How a tune sounds: its recording and link rows with their actions, the pin they share, and
 * the ways to add one, as data for whichever screen draws them. The sheets those ways open are
 * the screen's; this holds only whether each is open.
 */
export function useTuneMedia(
  tuneId: string,
  {
    recordings,
    links,
    confirm,
    startRecording,
  }: {
    /** This tune's recordings in position order, read by the screen that mounts this. */
    recordings: readonly RecordingView[]
    links: readonly LocalRecordingLink[]
    confirm: (question: ConfirmQuestion) => Promise<boolean>
    /** Opens the recording flow filed under the tune. */
    startRecording: (options: { tuneId: string; source: Source }) => void
  },
): TuneMediaData {
  const db = useDb()
  const analytics = useAnalytics()
  const online = useOnline()
  const engine = useSyncEngine()
  const providers = useSearchProviders()
  const refuseAtLimit = useRecordingLimitGate()
  const reportLastPlace = useLastPlaceReport()
  const heldBack = useRecordingHeldBack()
  const recordingExport = useRecordingExport()
  const toast = useToast()
  const [pasting, setPasting] = useState(false)
  const [finding, setFinding] = useState(false)
  const [linking, setLinkingOpen] = useState(false)
  const [focusAfterLinking, setFocusAfterLinking] = useState(false)
  const focusedAfterLinking = useCallback(() => setFocusAfterLinking(false), [])
  // Closing the sheet may leave the control that opened it gone, replaced by the add button or
  // by a start card drawn again, so focus goes to whichever shows.
  const setLinking = useCallback((open: boolean) => {
    setLinkingOpen(open)
    if (!open) setFocusAfterLinking(true)
  }, [])
  const [startCardTakesFocus, setStartCardTakesFocus] = useState(false)
  const startCardFocused = useCallback(() => setStartCardTakesFocus(false), [])
  // The pin is read here rather than passed down, beside the link rows that change it. A pin
  // naming a row of another tune never matches one of this tune's rows.
  const userTune = useUserTune(tuneId)
  const pinnedRecordingId = userTune?.play_recording_id ?? null
  const pinnedLinkId = userTune?.play_link_id ?? null
  const { error, pending, run, retry, setUploadError } = useRecordingActionsWith({
    confirm,
    subject: tuneId,
  })
  useResetOnChange(tuneId, () => {
    setPasting(false)
    setFinding(false)
    setLinkingOpen(false)
    setFocusAfterLinking(false)
    setStartCardTakesFocus(false)
    setUploadError(null)
  })

  // One chosen service skips the list of services: the item names it and goes straight there.
  const only = providers?.size === 1 ? [...providers][0]! : null
  const tuneRead = useLiveQuery(async () => ({ tune: await db.tunes.get(tuneId) }), [db, tuneId])
  // Read ahead of the tap, since the tab has to open before anything is awaited.
  const prefill = tuneRead && prefillFor(tuneRead.tune)
  const searchElsewhere = (provider: Provider) =>
    run(async () => {
      const message = await openServiceSearch(
        engine,
        searchQuery(prefill ?? ''),
        provider,
        PROVIDER_LABELS[provider],
        () => analytics.send('find_recordings_used', { service: serviceOf(provider) }),
      )
      if (message) throw new Error(message)
    })
  const find: MenuItem =
    only && !searchesInApp(only)
      ? {
          label: searchService(PROVIDER_LABELS[only]),
          icon: Search,
          opensTab: true,
          onPress: () => searchElsewhere(only),
        }
      : {
          label: only ? searchService(PROVIDER_LABELS[only]) : SEARCH_ONLINE,
          icon: Search,
          onPress: () => setFinding(true),
        }

  // A live recording that already came from this link's page is the link's audio saved.
  const canImport = (link: LocalRecordingLink) =>
    IMPORTABLE_PROVIDERS.some((provider) => provider === link.provider) &&
    !!link.provider_ref &&
    !recordings.some((view) => view.recording.origin_url === link.url)

  const pinAction = (item: PlayerItem) =>
    userTune &&
    (() => {
      haptic()
      run(() => setPlaySource(db, userTune.id, item))
    })
  // Asks before running `remove`; only the confirm button removes the row.
  const removeAfterAsking = (kind: TuneRow['kind'], remove: () => Promise<void>) => () => {
    void (async () => {
      let title: string | undefined
      try {
        // The question names the tune, so a press before the page's read lands reads it here.
        title = tuneRead?.tune?.title ?? (await db.tunes.get(tuneId))?.title
      } catch (error) {
        // A failed read shows on the row's error line, like a failed removal.
        run(() => Promise.reject(error))
        return
      }
      if (title === undefined) {
        run(() => Promise.reject(new Error(TUNE_NOT_FOUND)))
        return
      }
      // The last row's menu held focus, so once that row is gone the start card takes it.
      const last = recordings.length + links.length === 1
      if (await confirm(removeRowQuestion(kind, title))) {
        run(async () => {
          await remove()
          if (last) setStartCardTakesFocus(true)
        })
      }
    })()
  }
  const canShareLinks = canShare()
  // Share needs the person's tap to still be live when the sheet opens, so it shows only for
  // audio this device holds and the browser can share.
  const shareableRecordings = useMemo(() => {
    const timeZone = localTimeZone()
    return new Set(
      recordings
        .filter((view) =>
          canShareSelection([{ view, readiness: exportReadiness(view, online) }], timeZone),
        )
        .map((view) => view.recording.id),
    )
  }, [recordings, online])

  const linkActions = (link: LocalRecordingLink, pinned: boolean): MediaRowActions =>
    tuneRowActions({
      kind: 'link',
      pinned,
      onPin: pinAction({ kind: 'link', id: link.id }),
      onAddToRecordings: canImport(link)
        ? () => {
            if (refuseAtLimit('save_archive_recording')) return
            run(async () => {
              const recordingId = await addRecordingFromLink(db, link.id)
              analytics.send('archive_recording_saved', {
                source_archive: 'slippery_hill',
                recording_id: recordingId,
                tune_id: tuneId,
              })
              void reportLastPlace([recordingId])
            })
          }
        : undefined,
      onShare: canShareLinks
        ? () => run(() => shareUnlessCancelled({ title: displayTitle(link), url: link.url }))
        : undefined,
      onCopyLink: () =>
        run(async () => {
          await navigator.clipboard.writeText(link.url)
          toast.show(LINK_COPIED)
        }),
      onRemove: removeAfterAsking('link', async () => {
        await removeLink(db, link.id)
        analytics.send('link_removed', { service: serviceOf(link.provider), link_id: link.id })
      }),
    })

  const recordingActions = (view: RecordingView, pinned: boolean): MediaRowActions => {
    const { id } = view.recording
    return tuneRowActions({
      kind: 'recording',
      pinned,
      // A recording the plan does not play cannot become what the tune's lists play first.
      onPin: heldBack(id) ? undefined : pinAction({ kind: 'recording', id }),
      onShare: shareableRecordings.has(id)
        ? () => recordingExport.exportOne(view, 'share')
        : undefined,
      onRemove: removeAfterAsking('recording', async () => {
        // A second press finds the recording already out of the tune, with nothing to report.
        const current = await db.recordings.get(id)
        if (current && !current.deleted_at && !current.tune_id) return
        await updateRecording(db, id, { tune_id: null })
        reportRecordingUnfiled(analytics, view.recording)
      }),
    })
  }

  const openLinking = () => {
    setUploadError(null)
    setLinking(true)
  }
  const findItem: MenuItem = { ...find, refused: online ? undefined : SEARCH_NEEDS_CONNECTION }

  return {
    userTune,
    recordingRows: recordings.map((view) => {
      const pinned = view.recording.id === pinnedRecordingId
      return {
        view,
        pinned,
        actions: recordingActions(view, pinned),
        error: retryKind(view) === 'upload' ? view.file?.error : null,
      }
    }),
    linkRows: links.map((link) => {
      const pinned = link.id === pinnedLinkId
      return { link, pinned, actions: linkActions(link, pinned) }
    }),
    empty: recordings.length === 0 && links.length === 0,
    error: error ?? recordingExport.error,
    setError: setUploadError,
    pending,
    retry,
    addItems: [
      {
        label: RECORD,
        icon: CircleDot,
        onPress: () => startRecording({ tuneId, source: 'tune' }),
      },
      { label: LINK_RECORDING_ITEM, icon: AudioWaveform, onPress: openLinking },
      { label: PASTE_LINK, icon: Link, onPress: () => setPasting(true) },
      findItem,
    ],
    find: findItem,
    prefill,
    only,
    linking,
    setLinking,
    focusAfterLinking,
    focusedAfterLinking,
    pasting,
    setPasting,
    finding,
    setFinding,
    startCardTakesFocus,
    startCardFocused,
  }
}
