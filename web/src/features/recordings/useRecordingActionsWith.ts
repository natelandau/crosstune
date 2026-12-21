import { ArrowRight, ExternalLink, Scissors, SquareSplitHorizontal, Trash2 } from 'lucide-react'
import { useCallback, useState } from 'react'
import { canSplit } from '../../billing/plan'
import { isFailedWithoutAudio } from '../../billing/playingRecordings'
import { usePlanOrUnknown } from '../../billing/usePlan'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { recordingOrigin } from '../../usage/origin'
import { deleteRecording, retryUpload } from '../../commands/recordings'
import { setPlaySource } from '../../commands/tunes'
import { useAction } from '../../ui/useAction'
import { useLatest } from '../../ui/useLatest'
import { useDb } from '../../db/DbProvider'
import { useSyncEngine } from '../../sync/SyncProvider'
import { DELETE } from '../../ui/confirmCopy'
import type { ConfirmQuestion } from '../../ui/confirmQuestion'
import type { MenuItem } from '../../ui/menuTypes'
import type { RowAction } from '../../ui/rowTypes'
import { useRecordingLimitGate } from '../plan/useRecordingLimitGate'
import { isPlaying, usePlayer } from '../player/usePlayer'
import { pinRowAction } from '../tune/playSourceText'
import { TRIM } from '../practice/trimCopy'
import { DELETE_WHILE_SPLITTING, SPLIT } from '../practice/splitCopy'
import { openOn } from './recordingCopy'
import { GO_TO_TUNE } from './recordingNames'
import { deleteRecordingMessage, originLink } from './recordingRow'
import type { RecordingView } from './useRecordings'
import { openExternal } from '../../platform/openExternal'

const DELETE_RECORDING_TITLE = 'Delete this recording?'

export interface RecordingActions {
  /** One line for every refusal a list of recordings can report, wherever the control sits. */
  error: string | null
  /** True while a row action is in flight. */
  pending: boolean
  /** Takes an upload's refusal, and null as a fresh pick clears whatever the line held. */
  setUploadError: (message: string | null) => void
  /** Runs any other mutation the same list offers, reporting it on the same one line. */
  run: (action: () => Promise<unknown>) => void
  /** Retries a stuck recording, or opens the Plan sheet when the plan has no room for it. */
  retry: (view: RecordingView, kind: 'upload' | 'transcode') => void
  /** A Recordings screen row's swipe, hover, and menu actions: Delete alone, since the row
   * opens the recording's page. A tune's page offers Remove from Tune instead. The same function
   * on every render. */
  actionsFor: (view: RecordingView) => RowAction[]
  /**
   * The recording page's menu: trim it, split it, pin it, go to its tune, open it on the site
   * it came from, export it, delete it. Split is also the way a recording that must be split
   * to upload gets there.
   */
  pageMenuFor: (view: RecordingView) => MenuItem[]
}

export interface RecordingActionsOptions {
  /** Names what the list shows. A refusal that lands after it changes is dropped rather than
   * shown against the next subject. */
  subject?: unknown
  /** Left out where nothing offers Trim; only the recording page's menu does,
   * switching to the trim view in place. */
  onTrim?: () => void
  /** Why Trim cannot be used right now; the menu shows it disabled with this reason. */
  trimBlocked?: string
  /** Left out where nothing offers Split; only the recording page's menu does. */
  onSplit?: () => void
  /** Why Split cannot be used right now; the menu shows it disabled with this reason. */
  splitBlocked?: string
  /** Left out where nothing offers Go to tune; only the recording page's menu does. */
  onOpenTune?: (view: RecordingView) => void
  /** Left out where nothing offers pinning, such as an unfiled recording's page. */
  pin?: { userTuneId: string; recordingId: string | null }
  /** Left out where nothing offers export; only the recording page's menu does. */
  exportItems?: (view: RecordingView) => MenuItem[]
}

/**
 * What a list of recordings and the recording page do to a recording: unstick it, delete it
 * from the Recordings screen or the page, and on the page trim, split, pin, and export it, and
 * go to its tune. Pin and Trim need a recording the plan plays, and Split a plan that splits.
 * The caller supplies the confirmation.
 */
export function useRecordingActionsWith({
  confirm,
  subject,
  onTrim,
  trimBlocked,
  onSplit,
  splitBlocked,
  onOpenTune,
  pin,
  exportItems,
}: RecordingActionsOptions & {
  confirm: (question: ConfirmQuestion) => Promise<boolean>
}): RecordingActions {
  // The player's loaded recording is no exception: the server drops a trim of one without a place.
  const { holdsBack } = usePlayingRecordings()
  const refuseAtLimit = useRecordingLimitGate()
  const splits = canSplit(usePlanOrUnknown())
  const db = useDb()
  const analytics = useAnalytics()
  const engine = useSyncEngine()
  const player = usePlayer()
  const { error: actionError, pending, run: runAction, clear: clearAction } = useAction()
  const [uploadError, setUploadError] = useState<string | null>(null)

  // Both sources feed one line, so whichever of them reports next owns it outright. Clearing
  // only its own source would let the other one's older refusal surface behind it.
  const takeUploadError = (message: string | null) => {
    setUploadError(message)
    clearAction()
  }

  const subjectRef = useLatest(subject)
  const run = (action: () => Promise<unknown>) => {
    const mine = subjectRef.current
    setUploadError(null)
    runAction(async () => {
      try {
        await action()
      } catch (caught) {
        if (Object.is(subjectRef.current, mine)) throw caught
      }
    })
  }

  const remove = async (view: RecordingView) => {
    const ok = await confirm({
      title: DELETE_RECORDING_TITLE,
      message: deleteRecordingMessage(view),
      action: DELETE,
    })
    if (!ok) return
    const id = view.recording.id
    // The player keeps whatever it loaded, so the row's audio has to leave it before the blob
    // goes, or it would sit on a source nothing can serve.
    if (isPlaying(player, { kind: 'recording', id })) player.close()
    run(async () => {
      await deleteRecording(db, id)
      analytics.send('recording_deleted', {
        origin: recordingOrigin(view.recording),
        recording_id: id,
      })
    })
  }

  const retry = (view: RecordingView, kind: 'upload' | 'transcode') => {
    const id = view.recording.id
    // It takes no place until a retry gives it audio.
    if (isFailedWithoutAudio(view.recording) && refuseAtLimit('retry_recording')) return
    if (kind === 'transcode') {
      run(() => engine.retry(id))
      return
    }
    run(async () => {
      // The reset only puts the file back at the front of the queue; a pass is what sends it.
      await retryUpload(db, id)
      void engine.sync()
    })
  }

  const goToTuneAction = (view: RecordingView): RowAction | null =>
    onOpenTune && view.tuneId
      ? { label: GO_TO_TUNE, icon: ArrowRight, tone: 'neutral', onPress: () => onOpenTune(view) }
      : null

  // A piece still waiting for its cut plays from its parent's audio.
  const removeRef = useLatest(remove)
  const deleteAction = useCallback(
    (view: RecordingView): RowAction => ({
      label: DELETE,
      icon: Trash2,
      tone: 'error',
      disabled: view.holdsSplitAudio ? DELETE_WHILE_SPLITTING : undefined,
      onPress: () => void removeRef.current(view),
    }),
    [removeRef],
  )

  const openOriginAction = (view: RecordingView): RowAction | null => {
    const link = originLink(view.recording)
    if (!link) return null
    const { site, url } = link
    return {
      label: openOn(site),
      icon: ExternalLink,
      tone: 'neutral',
      onPress: () => openExternal(url),
    }
  }

  const pinAction = (view: RecordingView): RowAction | null => {
    const id = view.recording.id
    if (!pin || holdsBack(id) || pin.recordingId === id) return null
    return pinRowAction(() =>
      run(() => setPlaySource(db, pin.userTuneId, { kind: 'recording', id })),
    )
  }

  const actionsFor = useCallback(
    (view: RecordingView): RowAction[] => [deleteAction(view)],
    [deleteAction],
  )

  const pageMenuFor = (view: RecordingView): MenuItem[] => {
    return [
      ...[pinAction(view), goToTuneAction(view), openOriginAction(view)].filter(
        (action): action is RowAction => action !== null,
      ),
      ...(onTrim && !holdsBack(view.recording.id)
        ? [
            {
              label: TRIM,
              icon: Scissors,
              tone: 'neutral' as const,
              disabled: trimBlocked,
              onPress: onTrim,
            },
          ]
        : []),
      ...(onSplit && splits
        ? [
            {
              label: SPLIT,
              icon: SquareSplitHorizontal,
              tone: 'neutral' as const,
              disabled: splitBlocked,
              onPress: onSplit,
            },
          ]
        : []),
      ...(exportItems?.(view) ?? []),
      deleteAction(view),
    ]
  }

  return {
    error: uploadError ?? actionError,
    pending,
    setUploadError: takeUploadError,
    run,
    retry,
    actionsFor,
    pageMenuFor,
  }
}
