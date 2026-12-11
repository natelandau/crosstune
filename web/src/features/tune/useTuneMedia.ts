import { useLiveQuery } from 'dexie-react-hooks'
import { CircleDot, Download, FolderMinus, Link, Search, Trash2 } from 'lucide-react'
import { useState } from 'react'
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
import type { RowAction } from '../../ui/rowTypes'
import type { ConfirmQuestion } from '../../ui/confirmQuestion'
import {
  ADD_TO_RECORDINGS,
  FIND_RECORDINGS,
  SEARCH_NEEDS_CONNECTION,
  searchService,
} from '../links/findRecordingsCopy'
import {
  IMPORTABLE_PROVIDERS,
  openServiceSearch,
  prefillFor,
  searchesInApp,
  searchQuery,
} from '../links/serviceSearch'
import { PASTE_LINK } from '../links/pasteLinkCopy'
import { NEW_RECORDING } from '../capture/recordCopy'
import { REMOVE_FROM_TUNE } from '../recording/recordingPageCopy'
import { reportRecordingUnfiled } from '../recordings/reportRecordingFiled'
import { retryKind } from '../recordings/recordingRow'
import { useRecordingActionsWith } from '../recordings/useRecordingActionsWith'
import type { RecordingView } from '../recordings/useRecordings'
import { useSearchProviders } from '../settings/searchProviders'
import { useResetOnChange } from '../../ui/useResetOnChange'
import { pinRowAction } from './playSourceText'
import { REMOVE_FROM_TUNE_SHORT, REMOVE_LINK } from './tuneMediaCopy'
import { useLastPlaceReport } from '../plan/useLastPlaceReport'
import { useRecordingLimitGate } from '../plan/useRecordingLimitGate'
import { useUserTune } from './useUserTune'

export interface RecordingMediaRow {
  view: RecordingView
  pinned: boolean
  /** The row's swipe, hover, and menu actions: Remove from Tune alone, which keeps the
   * recording. Only the Recordings screen and the recording's page delete one. */
  actions: RowAction[]
  /** The file's upload refusal, when the row's retry is an upload. */
  error: string | null | undefined
}

export interface LinkMediaRow {
  link: LocalRecordingLink
  pinned: boolean
  actions: RowAction[]
}

export interface TuneMediaData {
  /** The tune's live user row, undefined until read or once it is gone. */
  userTune: LocalUserTune | undefined
  recordingRows: RecordingMediaRow[]
  linkRows: LinkMediaRow[]
  /** True when there is neither a recording nor a link to list. */
  empty: boolean
  /** One line for every refusal a row action or a retry reports. */
  error: string | null
  /** True while a row action is in flight. */
  pending: boolean
  retry: (view: RecordingView, kind: 'upload' | 'transcode') => void
  /** The ways to add a recording: record, paste a link, and find one. */
  addItems: MenuItem[]
  /** The last of those, also offered on its own by an empty Recordings section. */
  find: MenuItem
  /** What a search starts from, the tune's name and type; empty until read. */
  prefill: string | undefined
  /** The one chosen search service, or null when none or several are chosen. */
  only: Provider | null
  pasting: boolean
  setPasting: (open: boolean) => void
  finding: boolean
  setFinding: (open: boolean) => void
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
  const [pasting, setPasting] = useState(false)
  const [finding, setFinding] = useState(false)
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
    setUploadError(null)
  })

  // One chosen service skips the list of services: the item names it and goes straight there.
  const only = providers?.size === 1 ? [...providers][0]! : null
  // Read ahead of the tap, since the tab has to open before anything is awaited.
  const prefill = useLiveQuery(async () => prefillFor(await db.tunes.get(tuneId)), [db, tuneId])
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
          label: only ? searchService(PROVIDER_LABELS[only]) : FIND_RECORDINGS,
          icon: Search,
          onPress: () => setFinding(true),
        }

  // A live recording that already came from this link's page is the link's audio saved.
  const canImport = (link: LocalRecordingLink) =>
    IMPORTABLE_PROVIDERS.some((provider) => provider === link.provider) &&
    !!link.provider_ref &&
    !recordings.some((view) => view.recording.origin_url === link.url)

  const linkActions = (link: LocalRecordingLink, pinned: boolean): RowAction[] => [
    ...(userTune
      ? [
          pinRowAction(pinned, () =>
            run(() =>
              setPlaySource(db, userTune.id, pinned ? null : { kind: 'link', id: link.id }),
            ),
          ),
        ]
      : []),
    ...(canImport(link)
      ? [
          {
            label: ADD_TO_RECORDINGS,
            short: 'Add',
            icon: Download,
            tone: 'neutral' as const,
            onPress: () => {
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
            },
          },
        ]
      : []),
    {
      label: REMOVE_LINK,
      icon: Trash2,
      tone: 'error',
      onPress: () =>
        run(async () => {
          await removeLink(db, link.id)
          analytics.send('link_removed', { service: serviceOf(link.provider), link_id: link.id })
        }),
    },
  ]

  const removeFromTune = (view: RecordingView): RowAction => ({
    label: REMOVE_FROM_TUNE,
    short: REMOVE_FROM_TUNE_SHORT,
    icon: FolderMinus,
    tone: 'error',
    onPress: () =>
      run(async () => {
        // A second press finds the recording already out of the tune, with nothing to report.
        const current = await db.recordings.get(view.recording.id)
        if (current && !current.deleted_at && !current.tune_id) return
        await updateRecording(db, view.recording.id, { tune_id: null })
        reportRecordingUnfiled(analytics, view.recording)
      }),
  })

  const findItem: MenuItem = { ...find, refused: online ? undefined : SEARCH_NEEDS_CONNECTION }

  return {
    userTune,
    recordingRows: recordings.map((view) => ({
      view,
      pinned: view.recording.id === pinnedRecordingId,
      actions: [removeFromTune(view)],
      error: retryKind(view) === 'upload' ? view.file?.error : null,
    })),
    linkRows: links.map((link) => {
      const pinned = link.id === pinnedLinkId
      return { link, pinned, actions: linkActions(link, pinned) }
    }),
    empty: recordings.length === 0 && links.length === 0,
    error,
    pending,
    retry,
    addItems: [
      {
        label: NEW_RECORDING,
        icon: CircleDot,
        onPress: () => startRecording({ tuneId, source: 'tune' }),
      },
      { label: PASTE_LINK, icon: Link, onPress: () => setPasting(true) },
      findItem,
    ],
    find: findItem,
    prefill,
    only,
    pasting,
    setPasting,
    finding,
    setFinding,
  }
}
