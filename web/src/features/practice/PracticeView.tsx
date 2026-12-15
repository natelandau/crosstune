import { Gauge, Music2, Repeat, SlidersHorizontal } from 'lucide-react'
import {
  useCallback,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
  type RefObject,
} from 'react'
import { useLatest } from '../../ui/useLatest'
import {
  PlaybackEngineContext,
  useEngineState,
  usePlaybackEngine,
} from '../player/PlaybackEngineProvider'
import type { PlaybackEngine } from '../player/playbackEngine'
import { effectiveIsolate, isDefaultIsolate, isMonoFromRow } from '../player/isolate/isolateSetting'
import type { PracticeBlock } from './practiceAvailability'
import { LOCKED_LOOPS_NOTICE } from './practiceCopy'
import { CONTROLS_CAPPED } from './EditorHeader'
import { LoopEditing } from './LoopEditing'
import { usePracticeCore } from './usePracticeCore'
import { usePracticeKeys, type PracticeKeyScope } from './usePracticeKeys'
import { usePracticeSettings } from './usePracticeSettings'
import { clamp } from '../../math'
import type { ShownPeaks } from '../../ui/player/peaks'
import { LOOPS_LABEL } from '../../ui/player/playerToolCopy'
import { ToolButton } from '../../ui/player/ToolButton'
import {
  isolateCaption,
  loopsCaption,
  pitchCaption,
  speedCaption,
  type ToolCaptionResult,
} from '../../ui/player/toolCaption'
import { ToolRow } from '../../ui/player/ToolRow'
import type { RecordingView } from '../recordings/useRecordings'
import { isAppleTouch } from '../../platform/appleTouch'
import { useHadContent } from '../../ui/useHadContent'
import { useToast } from '../../ui/Toast'
import { unusableWhen } from '../../ui/unusable'
import type { MarkedLoop } from '../../ui/player/LoopMarkRow'
import { ListenView, type ListenLoops } from './ListenView'
import { PANEL_NAMES, ToolPanels, type PanelTool } from './ToolPanels'
import { TransportRow } from './TransportRow'
/** Where `PracticeView` leaves the control focus was on, for the next view to take up. */
export interface SavedFocus {
  peek: () => string | null
  keep: (key: string | null) => void
}

interface PracticeViewProps {
  view: RecordingView
  /** The page's engine for the recording, from `useRecordingEngine`. */
  engine: PlaybackEngine
  /** Whether `engine` is the player's, holding the recording. */
  loaded: boolean
  /** The peaks for the recording's current trim range. */
  shown: ShownPeaks | null
  /** Why the waveform, transport, and tools cannot be used yet, such as a recording under way. */
  blocked?: PracticeBlock
  /** Set to what Escape does here; true when it did something. */
  escapeRef: RefObject<(() => boolean) | null>
  /**
   * The `data-focus-key` of the control focus was on when this view last unmounted, which a
   * fresh view puts focus back on as it mounts.
   */
  savedFocus: SavedFocus
  /** True while nothing sits over practice. */
  isTop: () => boolean
  /** Where its keys reach; left out, only practice itself. */
  keyScope?: PracticeKeyScope
  /**
   * Whether a running queue plays the recording now, so the queue leads its playback and no
   * line says a loop repeats. Left out, none does.
   */
  queuePlays?: boolean
  onError: (message: string | null) => void
}

/**
 * The recording page's player: Listen, with the Speed, Pitch, Isolate, and Loops tools, and loop
 * editing in place while the Loops tool has it open. It owns the tools, the zoom, and the
 * keyboard.
 *
 * Everything under it drives `engine`: the player's while it has the recording loaded,
 * otherwise the page's own for the unloaded recording, so playback never changes, and Play
 * loads the recording at the playhead.
 */
export function PracticeView({ engine, loaded, ...props }: PracticeViewProps) {
  const stageUnavailable = useEngineState(usePlaybackEngine(), (s) => s.stageUnavailable)
  return (
    <PlaybackEngineContext.Provider value={engine}>
      <PracticeBody
        {...props}
        engine={engine}
        loaded={loaded}
        stageUnavailable={stageUnavailable}
      />
    </PlaybackEngineContext.Provider>
  )
}

function PracticeBody({
  view,
  shown,
  blocked,
  escapeRef,
  savedFocus,
  isTop,
  keyScope,
  queuePlays = false,
  onError,
  engine,
  loaded,
  stageUnavailable,
}: PracticeViewProps & {
  /** The device cannot build an audio stage, so pitch and isolate will not be heard. */
  stageUnavailable: boolean
}) {
  const { recording } = view

  const core = usePracticeCore({
    view,
    engine,
    onError,
    focusAdrift: (focused) => focused.matches('[role="dialog"]'),
  })
  const { timeline, loops, content } = core
  // The loops tip waits until the recording has played on this view, as making a loop starts
  // from a place heard while it plays.
  const hasPlayed = useHadContent(timeline.playing)

  const toast = useToast()
  const { speed, pitch, isolate, changeSpeed, changePitch, changeIsolate } = usePracticeSettings({
    recording,
    onError,
    toast: (message) => toast.show(message),
  })

  // Speed, Pitch, or Isolate open in a panel, and whether the Loops tool has loop editing open.
  const [openTool, setOpenTool] = useState<PanelTool | null>(null)
  const [editingLoops, setEditingLoops] = useState(false)
  // Each panel tool's button, which its popover hangs from.
  const [toolButtons, setToolButtons] = useState<Record<PanelTool, HTMLButtonElement | null>>({
    speed: null,
    pitch: null,
    isolate: null,
  })
  // Stable, so React hands each button over once rather than on every render.
  const toolButtonRefs = useMemo(() => {
    const refFor = (tool: PanelTool) => (button: HTMLButtonElement | null) =>
      setToolButtons((buttons) =>
        buttons[tool] === button ? buttons : { ...buttons, [tool]: button },
      )
    return { speed: refFor('speed'), pitch: refFor('pitch'), isolate: refFor('isolate') }
  }, [])
  const loopsButton = useRef<HTMLButtonElement>(null)

  const isBlocked = blocked !== undefined
  // A block closes the open panel and loop editing for good, so neither reopens by itself once the
  // block lifts, and no pointer user is left facing controls that cannot be used.
  if (isBlocked && openTool !== null) setOpenTool(null)
  if (isBlocked && editingLoops) setEditingLoops(false)
  // Loop editing takes the place of Listen's scrubber, marks, and Repeating line, so focus on one
  // of them is lost as it opens, with Listen inert while it fades out. Focus goes to the detail
  // waveform instead, once it has a scale to draw at, unless something else has taken focus.
  const focusBeforeLoopEditing = useRef<Element | null>(null)
  const detailTakesFocus = useRef(false)
  const openLoopEditing = () => {
    if (!editingLoops) focusBeforeLoopEditing.current = document.activeElement
    setEditingLoops(true)
  }
  const { focusWaveform } = core
  useLayoutEffect(() => {
    const before = focusBeforeLoopEditing.current
    if (before && editingLoops) {
      focusBeforeLoopEditing.current = null
      detailTakesFocus.current = before !== document.body && isFocusLost(before)
    }
    if (!detailTakesFocus.current) return
    if (editingLoops && isFocusLost(document.activeElement)) focusWaveform()
    if (!editingLoops || !isFocusLost(document.activeElement)) detailTakesFocus.current = false
  })
  const leaveLoopEditing = () => {
    setEditingLoops(false)
    // Leaving goes with loop editing, so focus goes to the tool that opens it again.
    loopsButton.current?.focus()
  }
  const ownScope = useMemo(() => ({ root: content }), [content])
  usePracticeKeys(escapeRef, {
    ...loops.keyActions,
    scope: keyScope ?? ownScope,
    isTop,
    blocked: isBlocked,
    editingLoops,
    openLoopEditing,
    leaveLoopEditing,
    toolPanelOpen: openTool !== null,
  })

  // A list moving on remounts this view, Play included, so focus follows the
  // control it was on into the new one within the same commit. The saved focus is spent on mount
  // whether or not it lands, so it can never pull focus back later.
  useLayoutEffect(() => {
    const root = content.current
    const key = savedFocus.peek()
    savedFocus.keep(null)
    if (key) root?.querySelector<HTMLElement>(`[data-focus-key="${CSS.escape(key)}"]`)?.focus()
    return () => {
      const focused = document.activeElement
      if (!(focused instanceof HTMLElement) || !root?.contains(focused)) return
      savedFocus.keep(focused.closest<HTMLElement>('[data-focus-key]')?.dataset.focusKey ?? null)
    }
  }, [content, savedFocus])

  const unusable = !timeline.loaded || isBlocked
  const { lengthMs, bounds } = timeline
  const { waveformLoops, playback } = loops
  const markedLoops = useMemo<MarkedLoop[]>(
    () =>
      waveformLoops.map((loop) => ({
        id: loop.id,
        startMs: clamp(loop.startMs - bounds.startMs, 0, lengthMs),
        endMs: clamp(loop.endMs - bounds.startMs, 0, lengthMs),
        name: loop.name,
        color: String(loop.color),
      })),
    [waveformLoops, bounds.startMs, lengthMs],
  )
  // A loop wholly outside the trim has no stretch of the waveform to mark.
  const shownMarks = useMemo(
    () => markedLoops.filter((loop) => loop.endMs > loop.startMs),
    [markedLoops],
  )
  const selectRef = useLatest(loops.selectAnnouncing)
  const stopRef = useLatest(loops.stopRepeating)
  const onRepeat = useCallback(
    (id: string | null) => (id === null ? stopRef.current() : selectRef.current(id)),
    [selectRef, stopRef],
  )
  const onStopFromLine = useCallback(() => {
    stopRef.current()
    // The Repeating line goes with the loop, so focus moves to the play button under it.
    content.current?.querySelector<HTMLElement>('[data-focus-key="play"]')?.focus()
  }, [stopRef, content])
  const listenLoops = useMemo<ListenLoops>(
    () => ({
      marks: shownMarks,
      repeating: markedLoops.find((loop) => loop.id === playback.selectedId) ?? null,
      showsRepeatingLine: !queuePlays,
      onRepeat,
      onStopFromLine,
    }),
    [shownMarks, markedLoops, playback.selectedId, queuePlays, onRepeat, onStopFromLine],
  )
  const isMono = isMonoFromRow(recording)
  const isolateShown = effectiveIsolate(isolate, isMono)
  const panelCaptions: Record<PanelTool, ToolCaptionResult> = {
    speed: speedCaption(speed),
    pitch: pitchCaption(pitch),
    isolate: isolateCaption(isDefaultIsolate(isolateShown) ? 'off' : isolateShown.effect),
  }
  const panelTool = (tool: PanelTool, icon: ReactNode) => (
    <ToolButton
      ref={toolButtonRefs[tool]}
      icon={icon}
      name={PANEL_NAMES[tool]}
      {...panelCaptions[tool]}
      expanded={openTool === tool}
      onPress={() => {
        setOpenTool((open) => (open === tool ? null : tool))
        // Inside the tap, so iOS grants the audio context the Isolate panel's outline needs.
        if (tool === 'isolate') engine.prime()
      }}
    />
  )
  const tools = (
    <div inert={isBlocked} className={`${CONTROLS_CAPPED} ${unusableWhen(isBlocked)}`}>
      <ToolRow>
        {panelTool('speed', <Gauge aria-hidden />)}
        {panelTool('pitch', <Music2 aria-hidden />)}
        {panelTool('isolate', <SlidersHorizontal aria-hidden />)}
        <ToolButton
          ref={loopsButton}
          icon={<Repeat aria-hidden />}
          name={LOOPS_LABEL}
          {...loopsCaption(
            loops.selected
              ? { name: loops.selected.name, color: String(loops.selected.color) }
              : null,
          )}
          pressed={editingLoops}
          onPress={() => setEditingLoops((editing) => !editing)}
        />
      </ToolRow>
    </div>
  )

  const transport = (
    <div className={`${CONTROLS_CAPPED} flex flex-col items-center gap-2`}>
      <TransportRow
        playing={timeline.playing}
        repeatName={loops.repeatName}
        // Play on a recording the player has not loaded loads it, its length known or not.
        disabled={loaded ? unusable : isBlocked}
        onTogglePlay={timeline.togglePlay}
        onSkip={timeline.skip}
      />
      {/* iOS suspends a page whose screen locks, and with it the timer that wraps a repeating loop. */}
      {isAppleTouch() ? (
        <p
          data-locked-loops
          aria-hidden={loops.selected ? undefined : 'true'}
          className={`t-secondary text-secondary m-0 text-center ${loops.selected ? '' : 'invisible'}`}
        >
          {LOCKED_LOOPS_NOTICE}
        </p>
      ) : null}
    </div>
  )

  return (
    <div ref={content} className="flex min-h-0 flex-1 flex-col">
      <ListenView
        timeline={timeline}
        shown={shown}
        blocked={blocked}
        transport={transport}
        tools={tools}
        loops={listenLoops}
        loopEditing={
          editingLoops ? (
            <LoopEditing
              core={core}
              shown={shown}
              blocked={blocked}
              recordingId={recording.id}
              hasPlayed={hasPlayed}
              onError={onError}
              onDone={leaveLoopEditing}
            />
          ) : null
        }
      />
      <ToolPanels
        open={openTool}
        onClose={() => setOpenTool(null)}
        anchor={openTool && toolButtons[openTool]}
        settings={{
          speedPercent: speed,
          pitchCents: pitch,
          onSpeed: changeSpeed,
          onPitch: changePitch,
          stageUnavailable,
          isolate: {
            value: isolate,
            isMono,
            onChange: changeIsolate,
            subscribeOutline: engine.subscribeIsolateOutline,
            recordingId: recording.id,
          },
        }}
      />
      <p aria-live="polite" className="sr-only" data-practice-announcer>
        {timeline.announcement}
      </p>
    </div>
  )
}

/** Whether focus on `element` is lost: on the page itself, gone from it, or in a view leaving. */
function isFocusLost(element: Element | null): boolean {
  return (
    element === null ||
    element === document.body ||
    !element.isConnected ||
    element.closest('[inert]') !== null
  )
}
