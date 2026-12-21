import { Pencil, Plus, Trash2 } from 'lucide-react'
import { motion, useReducedMotion, type Variants } from 'motion/react'
import { useId, useMemo, useRef, useState, type ReactNode, type RefObject } from 'react'
import { updateLoop } from '../../commands/loops'
import { useDb } from '../../db/DbProvider'
import type { LocalRecordingLoop } from '../../db/types'
import { loopAt, newLoop, partSuggestions, placedLoop } from '../../domain/loopModel'
import type { Bounds, PlacedLoop, Span } from '../../domain/loopModel'
import { clamp } from '../../math'
import {
  ENTERS_FIRST_LEAVES_LAST,
  FIRST_RUN_MOTION,
  LEAVES_FIRST_ENTERS_LAST,
  REDUCED_FADE,
} from '../../theme/motion'
import { AttentionRing } from '../../ui/AttentionRing'
import { Button } from '../../ui/Button'
import { Capsule } from '../../ui/Capsule'
import { DONE } from '../../ui/confirmCopy'
import { FilterRow } from '../../ui/FilterRow'
import { IconButton } from '../../ui/IconButton'
import { MenuAtPoint } from '../../ui/Menu'
import type { ShownPeaks } from '../../ui/player/peaks'
import { ZoomControl } from '../../ui/player/ZoomControl'
import { unusableWhen } from '../../ui/unusable'
import { useFocusWhenReplaced } from '../../ui/useFocusWhenReplaced'
import { RENAME } from '../lists/listsCopy'
import { usePlayhead, usePlayheadWhere } from '../player/playheadClock'
import { formatPreciseDuration } from '../../text/format'
import { ClaimedTip } from '../tips/ClaimedTip'
import { tipCopy, useShowingTipInput } from '../tips/tipCopy'
import { useTip } from '../tips/useTip'
import { CONTROLS_CAPPED } from './EditorHeader'
import { LoopSwitcher } from './LoopSwitcher'
import { ZOOM_STEP } from './panel'
import type { PracticeBlock } from './practiceAvailability'
import { LOOP_END, LOOP_START } from './LoopHandle'
import { DELETE_LOOP, LOOP_LENGTH, LOOP_NAME_SUGGESTIONS, NEW_LOOP } from './practiceCopy'
import { PracticeOverview, PracticeWaveformSlot } from './PracticeSurface'
import { NEW_LOOP_REASON, useLoopCommands } from './useLoopCommands'
import { selectAnnouncing } from './selectAnnouncing'
import type { LoopPlayback } from './useLoopPlayback'
import type { PracticeLoops } from './usePracticeLoops'
import { slotProps, type PracticeCore } from './usePracticeCore'
import type { PracticeTimeline } from './usePracticeTimeline'

/**
 * How loop mode's parts come and go, under a parent that animates between `hidden` and `shown`:
 * the waveform grows into the zoomed view as the strip fades in, then the times and the loop row
 * rise into place. Leaving runs it backward. Reduced motion cross-fades instead.
 */
const WAVEFORM_MOTION: Variants = {
  hidden: { opacity: 0, scaleY: 0.85, transition: ENTERS_FIRST_LEAVES_LAST.hidden },
  shown: { opacity: 1, scaleY: 1, transition: ENTERS_FIRST_LEAVES_LAST.shown },
}
const FADE_MOTION: Variants = {
  hidden: { opacity: 0, transition: ENTERS_FIRST_LEAVES_LAST.hidden },
  shown: { opacity: 1, transition: ENTERS_FIRST_LEAVES_LAST.shown },
}
const ROW_MOTION: Variants = {
  hidden: { opacity: 0, y: 12, transition: LEAVES_FIRST_ENTERS_LAST.hidden },
  shown: { opacity: 1, y: 0, transition: LEAVES_FIRST_ENTERS_LAST.shown },
}

/**
 * Loop mode, in Listen's place while the Loops tool has it open: the whole recording, the zoomed
 * waveform with its zoom under it, the selected loop's times (or the playhead's), and the row
 * that switches, makes, and deletes loops, with Done to go back to Listen.
 */
export function LoopEditing({
  core,
  shown,
  blocked,
  recordingId,
  hasPlayed,
  onError,
  onDone,
}: {
  core: PracticeCore
  shown: ShownPeaks | null
  /** Why the recording cannot be used yet, which the clock gives way to. */
  blocked: PracticeBlock | undefined
  recordingId: string
  /** The recording has played on this view, which lets the loops tip show. */
  hasPlayed: boolean
  onError: (message: string | null) => void
  onDone: () => void
}) {
  const { timeline, loops } = core
  const isBlocked = blocked !== undefined
  const { placed } = loops.commands
  const { loaded, lengthMs } = timeline
  const { startMs: lowMs, endMs: highMs } = timeline.bounds
  const loopButtonsKey = useMemo(
    () =>
      loopButtonsKeyOf(placed, { startMs: lowMs, endMs: highMs }, (ms) =>
        loaded ? clamp(ms, 0, lengthMs) : 0,
      ),
    [placed, lowMs, highMs, loaded, lengthMs],
  )
  const playheadMs = sourceMs(timeline, usePlayheadWhere(timeline.playhead, loopButtonsKey))
  const [menu, setMenu] = useState<{ id: string; at: { x: number; y: number } } | null>(null)
  const menuRow = menu ? loops.rows.find((row) => row.id === menu.id) : undefined
  const newLoopRef = useRef<HTMLButtonElement>(null)
  const reduced = useReducedMotion() ?? false
  const noLoops = loops.rows.length === 0
  // The line over an empty waveform says what the card would, so the card waits for a loop.
  const loopsTip = useTip('loops', { ready: hasPlayed && !noLoops })
  // How to make a loop, in the loops tip's words for the pointer in use, while there is none.
  const howToInput = useShowingTipInput(noLoops)
  const howTo = howToInput ? tipCopy('loops', howToInput).line : undefined

  return (
    <>
      <motion.div variants={reduced ? REDUCED_FADE : FADE_MOTION}>
        <PracticeOverview timeline={timeline} loops={loops} shown={shown} blocked={isBlocked} />
      </motion.div>
      <motion.div variants={reduced ? REDUCED_FADE : WAVEFORM_MOTION} className="flex flex-col">
        <ZoomControl
          canZoomOut={timeline.canZoomOut && !isBlocked}
          canZoomIn={timeline.canZoomIn && !isBlocked}
          canFit={!!timeline.pxPerS && !isBlocked}
          onZoom={(direction) => timeline.zoom(direction === 'in' ? ZOOM_STEP : 1 / ZOOM_STEP)}
          onFit={loops.fit}
        >
          <PracticeWaveformSlot
            {...slotProps(core)}
            shown={shown}
            blocked={isBlocked}
            onLoopMenu={(id, at) => setMenu({ id, at })}
          >
            {/* Over the empty waveform, so it holds no row of its own, and lets every press
                through to the waveform under it. */}
            {howTo ? (
              <p
                data-loop-how-to
                className="t-secondary bg-page-translucent pointer-events-none absolute top-1/2 left-1/2 m-0 max-w-[calc(100%-1rem)] -translate-x-1/2 -translate-y-1/2 rounded-(--radius) px-3 py-1 text-center"
              >
                {howTo}
              </p>
            ) : null}
          </PracticeWaveformSlot>
        </ZoomControl>
      </motion.div>
      <motion.div
        variants={reduced ? REDUCED_FADE : ROW_MOTION}
        inert={isBlocked}
        className={`${CONTROLS_CAPPED} ${unusableWhen(isBlocked)}`}
      >
        <LoopEditingControls
          recordingId={recordingId}
          loops={loops.rows}
          playback={loops.playback}
          playheadMs={playheadMs}
          bounds={timeline.bounds}
          renamingId={loops.renamingId}
          partStructure={loops.partStructure}
          nameOf={loops.nameOf}
          canCreate={timeline.audioReady}
          canSwitch={timeline.loaded}
          attention={loopsTip.show}
          newLoopRef={newLoopRef}
          times={<LoopTimes timeline={timeline} selected={loops.selected} blocked={blocked} />}
          onCommand={timeline.settledPlayheadMs}
          onError={onError}
          announce={timeline.announce}
          // The row writes the chosen name; the field closes without saving its own text.
          onSuggestion={loops.endRename}
          // The playhead is the view's center, so the loop's start comes to it.
          onReveal={(span) => timeline.seek(span.startMs - timeline.bounds.startMs)}
          onSwitch={timeline.settle}
          onDone={onDone}
        />
        {/* The card's gap above is its own margin, inside its height, so it opens with the card. */}
        <ClaimedTip name="loops" tip={loopsTip} returnFocusRef={newLoopRef} className="mt-3" />
      </motion.div>
      <MenuAtPoint
        label={menuRow ? loops.nameOf(menuRow) : ''}
        at={menuRow && menu ? menu.at : null}
        onClose={() => setMenu(null)}
        entries={
          menuRow
            ? [
                {
                  id: 'rename',
                  label: RENAME,
                  icon: Pencil,
                  // After the menu has handed focus back, so the field keeps it as it opens.
                  onAction: () => requestAnimationFrame(() => loops.startRename(menuRow.id)),
                },
                {
                  id: 'delete',
                  label: DELETE_LOOP,
                  icon: Trash2,
                  tone: 'danger',
                  onAction: () => loops.commands.remove(menuRow.id),
                },
              ]
            : []
        }
      />
    </>
  )
}

/**
 * The selected loop's start, length, and end, or the playhead's time with none selected, on the
 * trimmed timeline. A block's reason takes its place.
 */
function LoopTimes({
  timeline,
  selected,
  blocked,
}: {
  timeline: PracticeTimeline
  selected: PracticeLoops['selected']
  blocked: PracticeBlock | undefined
}) {
  if (blocked !== undefined || !selected) {
    return (
      <p data-practice-clock className="t-heading t-num m-0 text-center">
        {blocked ?? <PlayheadTime timeline={timeline} />}
      </p>
    )
  }
  const trimStartMs = timeline.bounds.startMs
  const { startMs, endMs } = selected.span
  const times: [label: string, text: string][] = [
    [LOOP_START, formatPreciseDuration(Math.max(0, startMs - trimStartMs))],
    [LOOP_LENGTH, formatPreciseDuration(endMs - startMs)],
    [LOOP_END, formatPreciseDuration(Math.max(0, endMs - trimStartMs))],
  ]
  return (
    <p
      data-loop-times
      className="t-body t-num m-0 flex items-center justify-between gap-4 font-semibold"
    >
      {times.map(([label, text], i) => (
        <span key={label} className={i === 1 ? 'text-secondary font-medium' : undefined}>
          <span className="sr-only">{`${label} `}</span>
          {text}
        </span>
      ))}
    </p>
  )
}

/**
 * Loop mode's row: the loop switcher, then New Loop, Delete Loop, and Done, with `times` beside
 * the switcher on a wide row and above it on a narrow one. New Loop makes a loop at the playhead,
 * or selects the loop the playhead is in; Delete Loop deletes the selected loop. With no loops,
 * New Loop shows its name and Delete Loop is left out. The name suggestions show under the row
 * while a rename has some to offer. Times are on the source timeline; `loops` is sorted by start.
 */
export function LoopEditingControls({
  recordingId,
  loops,
  playback,
  playheadMs,
  bounds,
  renamingId,
  partStructure,
  nameOf,
  canCreate,
  canSwitch,
  attention,
  newLoopRef,
  times,
  onCommand,
  onError,
  announce,
  onSuggestion,
  onReveal,
  onSwitch,
  onDone,
}: {
  recordingId: string
  loops: readonly LocalRecordingLoop[]
  playback: LoopPlayback
  playheadMs: number
  /** The trim range. */
  bounds: Bounds
  /** The loop whose name field is open, if any. */
  renamingId: string | null
  partStructure: string | null
  /** A loop's name as practice shows it. */
  nameOf: (row: LocalRecordingLoop) => string
  /** False while there is no audio to place a loop by, which turns New Loop off. */
  canCreate: boolean
  /** False while the audio is not loaded, which turns the switcher's arrows off. */
  canSwitch: boolean
  /** Rings New Loop, while the loops tip explains it. */
  attention: boolean
  /** Set on New Loop, which the loops tip gives focus to as it closes. */
  newLoopRef: RefObject<HTMLButtonElement | null>
  /** The loop's times or the playhead's, which the row places by its width. */
  times: ReactNode
  /**
   * Runs ahead of New Loop, so it acts where the playhead shows. Returns the source time the
   * playhead settled at, where the loop goes.
   */
  onCommand: () => number
  onError: (message: string) => void
  announce: (text: string) => void
  /** A suggestion chip was pressed for the loop being renamed, after its label was written. */
  onSuggestion: (label: string) => void
  /** Brings a loop the switcher stepped to under the playhead. */
  onReveal: (span: Span) => void
  /** Runs ahead of a switcher step, so it acts where the playhead shows. */
  onSwitch: () => void
  onDone: () => void
}) {
  const db = useDb()
  const reasonId = useId()
  const deleteLoopRef = useRef<HTMLButtonElement>(null)
  const placed = useMemo(() => loops.map(placedLoop), [loops])
  const commands = useLoopCommands({
    recordingId,
    loops,
    placed,
    playback,
    playheadMs,
    bounds,
    announce,
    onError,
  })
  const { result, selected, report } = commands
  const nameById = (id: string) => {
    const row = loops.find((l) => l.id === id)
    return row ? nameOf(row) : ''
  }
  const empty = loops.length === 0

  // Inside another loop New Loop selects it; inside the selected one it has nothing to do.
  const inside = loopAt(playheadMs, commands.placed)
  const newOff = !canCreate || (inside ? inside.id === selected?.id : result.kind !== 'span')
  // With no audio the player's own status says why, so New Loop gives no reason of its own.
  const reason = canCreate && newOff ? NEW_LOOP_REASON(result, nameById) : null

  // Decided again at the playhead the command settled, which a momentum scroll can have moved.
  const pressNew = () => {
    const atMs = onCommand()
    const there = loopAt(atMs, commands.placed)
    if (there) {
      if (there.id !== playback.selectedId) {
        selectAnnouncing({ rows: loops, playback, nameOf, announce }, there.id)
      }
      return
    }
    commands.create(atMs)
  }

  // New Loop changes from a named button to an icon button with the first loop, and Delete Loop
  // leaves with the last, so a press on either moves focus to the New Loop that shows next.
  const actionFocus = useFocusWhenReplaced(() => newLoopRef.current, empty)
  const newLoopProps = {
    ref: newLoopRef,
    icon: Plus,
    label: NEW_LOOP,
    'aria-disabled': newOff,
    'aria-describedby': reason ? reasonId : undefined,
    onPress: () => {
      actionFocus.arm(newLoopRef.current)
      pressNew()
    },
  }

  const usedLabels = loops
    .filter((l) => l.id !== renamingId)
    .map((l) => l.label?.trim())
    .filter((l): l is string => !!l)
  const suggestions = renamingId ? partSuggestions(partStructure, usedLabels) : []

  return (
    <div data-loop-editing-row className="@container/loop-row flex flex-col gap-3">
      {/* Narrow, the times take a line above the switcher and the buttons; wide, all three share
          one line. Either way the buttons read in the same order, so Tab follows the eye. The
          stacking width stops growing with the text size, since the row's buttons do not grow. */}
      <div className="grid grid-cols-[minmax(0,1fr)_auto] items-center gap-x-2 gap-y-3 [grid-template-areas:'times_times'_'switcher_buttons'] @max-[min(22rem,352px)]/loop-row:grid-cols-1 @max-[min(22rem,352px)]/loop-row:[grid-template-areas:'times'_'switcher'_'buttons'] @min-[34rem]/loop-row:grid-cols-[minmax(0,1fr)_auto_minmax(0,1fr)] @min-[34rem]/loop-row:[grid-template-areas:'switcher_times_buttons']">
        <div className="min-w-0 justify-self-start [grid-area:switcher]">
          <LoopSwitcher
            loops={loops}
            playback={playback}
            nameOf={nameOf}
            disabled={!canSwitch}
            onCommand={onSwitch}
            onReveal={onReveal}
            announce={announce}
          />
        </div>
        <div className="min-w-0 [grid-area:times]">{times}</div>
        <div className="flex flex-wrap items-center justify-end gap-2 justify-self-end [grid-area:buttons]">
          <AttentionRing active={attention} repeats={FIRST_RUN_MOTION.loopPulseRepeats}>
            {empty ? (
              <Button variant="primary" {...newLoopProps} />
            ) : (
              <IconButton variant="neutral" {...newLoopProps} />
            )}
          </AttentionRing>
          {!empty && (
            <IconButton
              ref={deleteLoopRef}
              variant="destructive"
              icon={Trash2}
              label={DELETE_LOOP}
              aria-disabled={!selected}
              onPress={() => {
                if (!selected) return
                actionFocus.arm(deleteLoopRef.current)
                commands.remove(selected.id)
              }}
            />
          )}
          <Button label={DONE} onPress={onDone} />
        </div>
      </div>
      {reason ? (
        <p id={reasonId} className="sr-only">
          {reason}
        </p>
      ) : null}
      {suggestions.length > 0 && renamingId ? (
        <FilterRow label={LOOP_NAME_SUGGESTIONS}>
          {suggestions.map((label) => (
            <Capsule
              key={label}
              label={label}
              // A chip that took focus would blur the name field first, whose blur saves
              // the typed text before the chip's own name.
              preventFocusOnPress
              onPress={() => {
                updateLoop(db, renamingId, { label }).catch(report)
                onSuggestion(label)
              }}
            />
          ))}
        </FilterRow>
      ) : null}
    </div>
  )
}

/** The playhead's time to the tenth, which renders only when that text changes. */
function PlayheadTime({ timeline }: { timeline: PracticeTimeline }) {
  const { loaded, lengthMs } = timeline
  return usePlayhead(timeline.playhead, (ms) =>
    formatPreciseDuration(loaded ? clamp(ms, 0, lengthMs) : 0),
  )
}

/** A drawn playhead (trimmed timeline) held to the recording, on the source timeline. */
function sourceMs(timeline: PracticeTimeline, ms: number): number {
  return timeline.bounds.startMs + (timeline.loaded ? clamp(ms, 0, timeline.lengthMs) : 0)
}

/**
 * What New Loop and Delete Loop hang on at a drawn playhead (trimmed timeline, held to the
 * recording by `held`): the loop it is in and New Loop's result, so the row renders only when
 * either changes. Both hold while the playhead stays inside the loop it was last in, so playing
 * through a loop skips the lookups.
 */
function loopButtonsKeyOf(
  placed: readonly PlacedLoop[],
  bounds: Bounds,
  held: (ms: number) => number,
): (ms: number) => string {
  let last: { loop: PlacedLoop; key: string } | null = null
  return (ms) => {
    const atMs = bounds.startMs + held(ms)
    if (last && last.loop.startMs <= atMs && atMs < last.loop.endMs) return last.key
    const inside = loopAt(atMs, placed)
    const key = `${inside?.id ?? ''}|${newLoop(atMs, placed, bounds).kind}`
    last = inside ? { loop: inside, key } : null
    return key
  }
}
