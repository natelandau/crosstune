import { useLiveQuery } from 'dexie-react-hooks'
import { useCallback, useState } from 'react'
// eslint-disable-next-line no-restricted-imports -- Record control, in the record color
import { Button as AriaButton } from 'react-aria-components'
import { useLocation, useNavigate } from 'react-router'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import { useDb } from '../../db/DbProvider'
import { formatDuration } from '../../text/format'
import { recordingPlace } from '../plan/planCopy'
import { useLastPlaceReport } from '../plan/useLastPlaceReport'
import { PARTIAL_SAVE } from './recordingSession'
import { LiveWaveform } from './LiveWaveform'
import { savedRecordingPath } from './savedRecordingPath'
import {
  DONE,
  FILING_UNDER,
  INTERRUPTED_MESSAGE,
  LOCATION_NOTE_BODY,
  LOCATION_NOTE_TITLE,
  NEW_RECORDING,
  RECORDING_STOPPED,
  STOP,
} from './recordCopy'
import { type RecordTarget, useRecordState } from './RecordState'
import { type RecordSession, type SavedRecording, useRecordSession } from './useRecordSession'
import { LocationNote } from './LocationNote'
import { useLocationNote } from './useLocationNote'
import { useBackGuard } from '../../layout/backGuard'
import { useFailureReport } from '../../ui/useFailureReport'
import { useLatest } from '../../ui/useLatest'
import { useConfirm } from '../../ui/Confirm'
import { ErrorLine } from '../../ui/ErrorLine'
import { Sheet } from '../../ui/Sheet'
import { PRESS } from '../../ui/press'

/** The Record control on screen, the round button or the capsule, which the sheet grows out of. */
function recordControl(): Element | null {
  return (
    [...document.querySelectorAll('[data-record-control]')].find(
      (control) => control.getBoundingClientRect().width > 0,
    ) ?? null
  )
}

/**
 * The recorder, opened by the round Record button, the capsule, or a tune page through
 * `RecordStateProvider`. It is an overlay, never a route. Mount it inside the router, which it
 * holds still while a recording is live and moves on once one is saved.
 */
export function RecordSheet() {
  const { target } = useRecordState()
  // The recording stays mounted through the sheet's exit, after the state has let it go. Each
  // target is a new recording, so a new one remounts it.
  const [shown, setShown] = useState<{ target: RecordTarget; key: number } | null>(null)
  if (target && target !== shown?.target) setShown({ target, key: (shown?.key ?? 0) + 1 })
  const closed = useCallback(
    (mine: RecordTarget) => setShown((current) => (current?.target === mine ? null : current)),
    [],
  )
  if (!shown) return null
  return (
    <RecordingSheet
      key={shown.key}
      target={shown.target}
      open={target === shown.target}
      onClosed={closed}
    />
  )
}

function RecordingSheet({
  target,
  open,
  onClosed,
}: {
  target: RecordTarget
  open: boolean
  onClosed: (target: RecordTarget) => void
}) {
  const { close, saving } = useRecordState()
  const navigate = useNavigate()
  const pathRef = useLatest(useLocation().pathname)
  const confirm = useConfirm()
  const reportLastPlace = useLastPlaceReport()
  // The sheet closes as it saves, so what the save has to say has no line here.
  const reportFailure = useFailureReport()
  const { tuneId, source } = target

  const onSaved = async (recordingId: string, notice: string | null) => {
    if (notice) {
      await reportFailure({
        message: notice,
        alertTitle: notice === PARTIAL_SAVE ? undefined : RECORDING_STOPPED,
        cause: null,
      })
    }
    // After the alert closes, since an open one covers the toast while its time runs out.
    await reportLastPlace([recordingId])
  }

  const onDone = useCallback(
    (saved: SavedRecording | null) => {
      close(saved)
      if (!saved) return
      const path = savedRecordingPath(tuneId, pathRef.current)
      if (path) void navigate(path)
    },
    [close, navigate, pathRef, tuneId],
  )
  const note = useLocationNote()
  const session = useRecordSession({
    tuneId,
    source,
    confirm,
    onSaved: (recordingId, notice) => void onSaved(recordingId, notice),
    onDone,
    onSaving: saving,
    armed: note.armed,
    position: note.position,
  })
  const { phase, live, refuseDismiss, discard } = session

  // The browser's back would leave the recording behind the page it lands on, so it is refused.
  useBackGuard({ holds: () => refuseDismiss })

  const ended = phase === 'denied' || phase === 'failed'
  return (
    <Sheet
      isOpen={open}
      onOpenChange={(next) => {
        if (next) return
        if (live) void discard()
        else close(null)
      }}
      title={NEW_RECORDING}
      // Part height leaves Stop under a phone's bottom edge once the filing line or an alert shows.
      height="full"
      locked={refuseDismiss}
      origin={recordControl}
      cancel={ended ? null : { onPress: () => void discard(), isDisabled: !live }}
      primary={ended ? { label: DONE, onPress: () => close(null) } : undefined}
      onClosed={() => onClosed(target)}
    >
      {note.armed ? (
        <Recorder tuneId={tuneId} session={session} />
      ) : (
        note.showing && (
          <LocationNote
            title={LOCATION_NOTE_TITLE}
            body={LOCATION_NOTE_BODY}
            isAsking={note.asking}
            onContinue={note.proceed}
          />
        )
      )}
    </Sheet>
  )
}

function Recorder({ tuneId, session }: { tuneId: string | null; session: RecordSession }) {
  const { phase, live, showTimer, elapsedMs, levels, error, statusLabel, stop } = session
  const db = useDb()
  const { counted, limit } = usePlayingRecordings()
  const title = useLiveQuery(
    async () => (tuneId ? ((await db.tunes.get(tuneId))?.title ?? null) : null),
    [db, tuneId],
  )
  return (
    <div className="flex flex-col items-center gap-4 pt-2 text-center">
      {title && (
        <p className="t-secondary text-secondary">
          {FILING_UNDER} {title}
        </p>
      )}
      <p role="status" aria-live="polite" className="t-secondary text-secondary">
        {statusLabel}
      </p>
      {live && <LiveWaveform analyser={levels} paused={phase === 'interrupted'} active={live} />}
      {showTimer && (
        <p role="timer" aria-live="off" className="t-timer">
          {formatDuration(elapsedMs)}
        </p>
      )}
      {/* Another device can fill the last place while this records. */}
      {live && limit !== null && counted < limit && (
        <p className="t-secondary t-num text-secondary">{recordingPlace(counted + 1, limit)}</p>
      )}
      {phase === 'interrupted' && (
        <p role="alert" className="t-secondary text-warning">
          {INTERRUPTED_MESSAGE}
        </p>
      )}
      <ErrorLine error={phase === 'saved' ? null : error} place="stack" />
      {live && (
        <AriaButton
          isDisabled={phase === 'starting'}
          onPress={() => void stop()}
          data-lift
          className={`bg-record t-screen-title text-on-record not-disabled:hover:bg-record-hover mt-2 grid size-20 place-items-center rounded-full data-[disabled]:opacity-40 ${PRESS}`}
        >
          {STOP}
        </AriaButton>
      )}
    </div>
  )
}
