import {
  DEFAULT_PITCH_CENTS,
  DEFAULT_SPEED_PERCENT,
  PITCH_BADGE,
  SPEED_BADGE,
} from '../../ui/player/playerToolCopy'
import {
  useCallback,
  useContext,
  useEffect,
  useEffectEvent,
  useMemo,
  useRef,
  useState,
} from 'react'
import { canSplit } from '../../billing/plan'
import { usePlanOrUnknown } from '../../billing/usePlan'
import type { RecordingFile } from '../../db/recordings'
import type { LocalRecording } from '../../db/types'
import { OFFLINE } from '../../sync/labels'
import { useOnline } from '../../sync/SyncProvider'
import { useLatest } from '../../ui/useLatest'
import { loopHolds, useLoopFollow } from '../practice/useLoopFollow'
import { useLoops } from '../practice/useLoops'
import { DOWNLOAD_FAILED, DOWNLOADING, fileStateLabel, NOT_AVAILABLE } from '../../text/format'
import type { HeldSettings } from '../practice/practiceHolds'
import { DEFAULT_ISOLATE } from './isolate/isolateSetting'
import { useRowIsolate } from './isolate/useRowIsolate'
import type { PlaybackSettings, PlaybackState } from './playbackEngine'
import { useEngineState, usePlaybackEngine } from './PlaybackEngineProvider'
import type { Moving } from '../../ui/moving'
import { usePlayheadClock, type FrameSource } from './playheadClock'
import { playbackWindow, type PlaybackWindow } from './playbackWindow'
import { useCurrentAudio } from './useCurrentAudio'
import { FROM_THE_START, type PlayStart } from './usePlayer'
import { LoadFailedContext } from './usePlaybackQueue'
import { useRecordingDownload } from './useRecordingDownload'
import { useUploadLimits } from '../recordings/useUploadLimits'

/** How a recording plays outside its own page: its trim alone applies. */
const AS_RECORDED: Omit<PlaybackSettings, 'isMono'> = {
  speedPercent: DEFAULT_SPEED_PERCENT,
  pitchCents: DEFAULT_PITCH_CENTS,
  isolate: DEFAULT_ISOLATE,
}

export interface RecordingTransportOptions {
  recording: LocalRecording
  file: RecordingFile | null
  /** The recording's title, for the lock screen. */
  title: string
  /** What practice plays ahead of the row, which wins over the row's settings. */
  held: () => HeldSettings | null
  /** Plays the row's saved speed, pitch, Isolate, and loops; false plays the recording as
   * recorded, its trim alone applying. */
  appliesSavedSettings: boolean
  /** Where the first load starts. */
  start?: PlayStart
  /** What the playhead's frames run on, for a test to step them. */
  frames?: FrameSource
}

/** The engine's discrete facts, which render; the position moves through `playhead`. */
export type TransportState = Pick<
  PlaybackState,
  'playing' | 'lengthMs' | 'failed' | 'loop' | 'repeat'
>

export interface RecordingTransport {
  state: TransportState
  /**
   * The playhead, which moves every frame outside React while playing. Read a fact of it with
   * `usePlayhead`.
   */
  playhead: Moving<number>
  toggle: () => void
  seek: (ms: number) => void
  /** The speed badge, or null at the default speed. */
  speedText: string | null
  /** The pitch badge, or null at the default pitch. */
  pitchText: string | null
  /** The stored pitch cannot apply on this device. */
  pitchUnavailable: boolean
  /** What shows in place of the transport while there is no audio to play; null once there is. */
  status: string | null
  /** A retry can help: a download failed and the device is online. */
  canRetry: boolean
  retry: () => void
  /** Stops repeating: drops any held loop span, clears the loop, and turns repeat off. */
  repeatOff: () => void
}

/**
 * Loads a recording into the playback engine and keeps it there in step with its row. Mount it
 * keyed on the recording, since a later blob is taken as the same recording's blob replaced.
 * Unloads the engine on unmount.
 */
export function useRecordingTransport({
  recording,
  file,
  title,
  held,
  appliesSavedSettings,
  start = FROM_THE_START,
  frames,
}: RecordingTransportOptions): RecordingTransport {
  const engine = usePlaybackEngine()
  const online = useOnline()
  const uploadLimits = useUploadLimits()
  const splits = canSplit(usePlanOrUnknown())
  const { blob, failed, retry } = useRecordingDownload(recording, file)
  useCurrentAudio(recording, file)
  // As recorded, no loop plays, so none is followed.
  const loops = useLoops(recording.id)
  useLoopFollow(appliesSavedSettings ? loops : undefined, {
    blobStartMs: file?.blob_start_ms ?? 0,
    trimStartMs: recording.trim_start_ms,
  })

  // A read of the same row from IndexedDB can hand back a Blob that is not the same
  // object even though its content did not change, so the effect below keys on identity
  // (the recording and whether a blob exists) and reads the current blob through this ref,
  // kept in sync after every render rather than during it.
  const blobRef = useLatest(blob)
  const rowIsolate = useRowIsolate(recording)
  // Held settings win over the row's, and neither applies as recorded.
  const played = (): Omit<PlaybackSettings, 'isMono'> => {
    if (!appliesSavedSettings) return AS_RECORDED
    const hold = held()
    return {
      speedPercent: hold?.speedPercent ?? recording.speed_percent,
      pitchCents: hold?.pitchCents ?? recording.pitch_cents,
      isolate: hold?.isolate ?? rowIsolate.setting,
    }
  }
  const hasBlob = !!blob
  // Minted and revoked in the same effect (not useMemo, which StrictMode can
  // double-invoke without a matching cleanup) so every URL is revoked exactly once. Keyed on
  // the blob's own identity, not just whether one exists, so a trim that replaces this file's
  // blob in place (same recording, same "has a blob") still mints a fresh url for it rather
  // than going on playing the one it replaced.
  const [src, setSrc] = useState<string | null>(null)
  useEffect(() => {
    if (!blobRef.current) return
    const url = URL.createObjectURL(blobRef.current)
    // Setting the url here, next to where it is minted, is what lets the cleanup below
    // revoke the exact url this effect created rather than one a discarded StrictMode pass minted.
    setSrc(url)
    return () => {
      URL.revokeObjectURL(url)
      setSrc(null)
    }
    // A join replaces a capture's chunks with one stored blob and deletes the chunks the
    // current url reads, so `chunked` is part of the identity.
  }, [recording.id, hasBlob, file?.blob_rev, file?.blob_start_ms, file?.chunked, blobRef])

  // The exact fields playbackWindow reads, named here so adding one it reads without adding
  // it here is a visible omission rather than a silently missed dependency.
  const blobStartMs = file?.blob_start_ms ?? null
  const localDurationMs = file?.local_duration_ms ?? null
  const span = useMemo<PlaybackWindow | null>(() => {
    if (blobStartMs === null) return null
    return playbackWindow(
      {
        trim_start_ms: recording.trim_start_ms,
        trim_end_ms: recording.trim_end_ms,
        source_duration_ms: recording.source_duration_ms,
      },
      { blob_start_ms: blobStartMs, local_duration_ms: localDurationMs },
    )
  }, [
    blobStartMs,
    localDurationMs,
    recording.trim_start_ms,
    recording.trim_end_ms,
    recording.source_duration_ms,
  ])

  // The blob identity backing the current `span`, computed fresh every render exactly like
  // `span` itself. `loadedBlobIdentity` (set only when a load actually runs) lags behind it
  // by one render whenever the blob is replaced: React re-renders with the new file, and so a
  // fresh `span`, before the mint effect above has minted the new blob a `src` and the `[src]`
  // effect has had a chance to load it. Comparing the two tells the effects below whether the
  // recording they would adjust is the one actually loaded, or one already superseded and
  // about to be replaced by the load this same render also triggers.
  const blobIdentity = `${recording.id}:${hasBlob}:${file?.blob_rev ?? ''}:${blobStartMs}:${file?.chunked ?? false}`
  const loadedBlobIdentity = useRef<string | null>(null)

  // Every recording reaches the player from a Play tap, so its first url loads and plays it.
  // Any later url is the same recording's blob replaced (a trim landing), which keeps its
  // place and plays only if it was playing. `src` is the only reactive trigger; the event
  // always reads the latest span, settings, and title.
  const onSrcReady = useEffectEvent(() => {
    if (!src || !span) return
    const replaced = loadedBlobIdentity.current === null ? null : engine.getState()
    engine.load(
      src,
      span,
      { ...played(), isMono: rowIsolate.isMono },
      { title },
      { keepLoop: !!replaced },
    )
    if (replaced) {
      engine.seek(replaced.positionMs)
    } else {
      if (start.at > 0) engine.seek(start.at)
      // Repeating moves a start outside the loop to the loop's start, as selecting it does.
      // The loop follows its row from here, so a range handed over before the row read holds.
      if (start.loop && appliesSavedSettings) {
        engine.setLoop(start.loop)
        engine.setRepeat(true)
      }
    }
    if (!replaced || replaced.playing) engine.play()
    loadedBlobIdentity.current = blobIdentity
  })
  useEffect(() => {
    onSrcReady()
  }, [src])

  // A trim narrowing the window while the same blob keeps playing: keeps position and
  // playing state, unlike a full reload.
  const onSpanChange = useEffectEvent(() => {
    if (!src || !span || loadedBlobIdentity.current !== blobIdentity) return
    engine.setWindow(span)
  })
  useEffect(() => {
    onSpanChange()
  }, [span])

  // A speed or pitch change from another device, or a settled one from practice:
  // adjusts the running graph without restarting or moving playback. One effect per field, so
  // a write of one never re-applies the other's stored value over a newer live one.
  // A value practice is still settling wins over the stored one, which can be
  // practice's own earlier write landing. The recording's page taking up a playback that played
  // as recorded applies every saved setting in place, the same way.
  const onSpeedChange = useEffectEvent(() => {
    if (!src || loadedBlobIdentity.current !== blobIdentity) return
    engine.setSpeed(played().speedPercent)
  })
  useEffect(() => {
    onSpeedChange()
  }, [recording.speed_percent, appliesSavedSettings])
  const onPitchChange = useEffectEvent(() => {
    if (!src || loadedBlobIdentity.current !== blobIdentity) return
    engine.setPitch(played().pitchCents)
  })
  useEffect(() => {
    onPitchChange()
  }, [recording.pitch_cents, appliesSavedSettings])

  // A stored isolate setting or a measured mono flag, applied as speed and pitch are.
  const onIsolateChange = useEffectEvent(() => {
    if (!src || loadedBlobIdentity.current !== blobIdentity) return
    engine.setIsolate(played().isolate, rowIsolate.isMono)
  })
  useEffect(() => {
    onIsolateChange()
  }, [rowIsolate, appliesSavedSettings])

  // A rename touches only what the lock screen shows.
  const onTitleChange = useEffectEvent(() => {
    if (!src || loadedBlobIdentity.current !== blobIdentity) return
    engine.setMetadata({ title })
  })
  useEffect(() => {
    onTitleChange()
  }, [title])

  useEffect(() => {
    return () => engine.unload()
  }, [engine])

  const reportLoadFailed = useContext(LoadFailedContext)
  const unloadable = !src && failed
  useEffect(() => {
    if (unloadable) reportLoadFailed(recording.id)
  }, [unloadable, reportLoadFailed, recording.id])

  const playing = useEngineState(engine, (s) => s.playing)
  const lengthMs = useEngineState(engine, (s) => s.lengthMs)
  const failedToPlay = useEngineState(engine, (s) => s.failed)
  const loop = useEngineState(engine, (s) => s.loop)
  const repeat = useEngineState(engine, (s) => s.repeat)
  const stageUnavailable = useEngineState(engine, (s) => s.stageUnavailable)
  const state = useMemo<TransportState>(
    () => ({ playing, lengthMs, failed: failedToPlay, loop, repeat }),
    [playing, lengthMs, failedToPlay, loop, repeat],
  )
  const playhead = usePlayheadClock(engine, { frames })

  const toggle = useCallback(() => {
    if (engine.getState().playing) engine.pause()
    else engine.play()
  }, [engine])
  const seek = useCallback((ms: number) => engine.seek(ms), [engine])
  const repeatOff = useCallback(() => {
    // As deselecting does, so a drag's hold cannot outlive the loop it held.
    loopHolds(engine).drop()
    engine.setLoop(null)
    engine.setRepeat(false)
  }, [engine])
  // A playback that goes on as recorded, such as a list taking up the recording the page was
  // practicing, stops repeating the page's loop.
  const onPlaysAsRecorded = useEffectEvent(() => {
    if (appliesSavedSettings || !src || loadedBlobIdentity.current !== blobIdentity) return
    repeatOff()
  })
  useEffect(() => {
    onPlaysAsRecorded()
  }, [appliesSavedSettings])

  const status = src
    ? null
    : (!online
        ? OFFLINE
        : failed
          ? DOWNLOAD_FAILED
          : recording.state === 'ready'
            ? DOWNLOADING
            : fileStateLabel(recording, file ?? undefined, uploadLimits, splits)) || NOT_AVAILABLE

  const speedPercent = appliesSavedSettings ? recording.speed_percent : DEFAULT_SPEED_PERCENT
  const pitchCents = appliesSavedSettings ? recording.pitch_cents : DEFAULT_PITCH_CENTS
  return {
    state,
    playhead,
    toggle,
    seek,
    speedText: speedPercent !== DEFAULT_SPEED_PERCENT ? SPEED_BADGE(speedPercent) : null,
    pitchText: pitchCents !== DEFAULT_PITCH_CENTS ? PITCH_BADGE(pitchCents) : null,
    pitchUnavailable: stageUnavailable && pitchCents !== DEFAULT_PITCH_CENTS,
    status,
    // Offline refuses the tap by not offering it, rather than leaving a control that cannot work.
    canRetry: !src && failed && online,
    retry,
    repeatOff,
  }
}
