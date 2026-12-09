import { Pencil, Plus, Trash2 } from 'lucide-react'
import { useId, useMemo, useRef, useState } from 'react'
import { updateLoop } from '../../commands/loops'
import { useDb } from '../../db/DbProvider'
import type { LocalRecordingLoop } from '../../db/types'
import { loopAt, newLoop, partSuggestions, placedLoop } from '../../domain/loopModel'
import type { Bounds, PlacedLoop, Span } from '../../domain/loopModel'
import { clamp } from '../../math'
import { FIRST_RUN_MOTION } from '../../theme/motion'
import { AttentionRing } from '../../ui/AttentionRing'
import { Button } from '../../ui/Button'
import { Capsule } from '../../ui/Capsule'
import { DONE } from '../../ui/confirmCopy'
import { FilterRow } from '../../ui/FilterRow'
import { MenuAtPoint } from '../../ui/Menu'
import type { ShownPeaks } from '../../ui/player/peaks'
import { ZoomControl } from '../../ui/player/ZoomControl'
import { unusableWhen } from '../../ui/unusable'
import { RENAME } from '../lists/listsCopy'
import { usePlayhead, usePlayheadWhere } from '../player/playheadClock'
import { formatPreciseDuration } from '../../text/format'
import { ClaimedTip } from '../tips/ClaimedTip'
import { useTip } from '../tips/useTip'
import { CONTROLS_CAPPED } from './EditorHeader'
import { LoopSwitcher } from './LoopSwitcher'
import { ZOOM_STEP } from './panel'
import type { PracticeBlock } from './practiceAvailability'
import { DELETE_LOOP, LOOP_NAME_SUGGESTIONS, NEW_LOOP, SET_END, SET_START } from './practiceCopy'
import { PracticeOverview, PracticeWaveformSlot } from './PracticeSurface'
import { NEW_LOOP_REASON, useLoopCommands } from './useLoopCommands'
import { selectAnnouncing } from './selectAnnouncing'
import type { LoopPlayback } from './useLoopPlayback'
import { slotProps, type PracticeCore } from './usePracticeCore'
import type { PracticeTimeline } from './usePracticeTimeline'

/**
 * Loop editing, in the waveform's place while the Loops tool has it open: the whole recording,
 * the zoomed waveform with its zoom over the corner, the playhead's time, and the row that makes,
 * deletes, and switches loops, with Done to go back to Listen.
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
  const mainButtonKey = useMemo(
    () =>
      mainButtonKeyOf(placed, { startMs: lowMs, endMs: highMs }, (ms) =>
        loaded ? clamp(ms, 0, lengthMs) : 0,
      ),
    [placed, lowMs, highMs, loaded, lengthMs],
  )
  const playheadMs = sourceMs(timeline, usePlayheadWhere(timeline.playhead, mainButtonKey))
  const [menu, setMenu] = useState<{ id: string; at: { x: number; y: number } } | null>(null)
  const menuRow = menu ? loops.rows.find((row) => row.id === menu.id) : undefined

  return (
    <>
      <PracticeOverview timeline={timeline} loops={loops} shown={shown} blocked={isBlocked} />
      <ZoomControl
        canZoomOut={timeline.canZoomOut && !isBlocked}
        canZoomIn={timeline.canZoomIn && !isBlocked}
        canFit={!!timeline.pxPerS && !isBlocked}
        onZoom={(direction) => timeline.zoom(direction === 'in' ? ZOOM_STEP : 1 / ZOOM_STEP)}
        onFit={loops.fit}
      >
        <div data-waveform-slot>
          <PracticeWaveformSlot
            {...slotProps(core)}
            shown={shown}
            blocked={isBlocked}
            onLoopMenu={(id, at) => setMenu({ id, at })}
          />
        </div>
      </ZoomControl>
      <p data-practice-clock className="t-heading t-num m-0 text-center">
        {blocked ?? <PlayheadTime timeline={timeline} />}
      </p>
      <div inert={isBlocked} className={`${CONTROLS_CAPPED} ${unusableWhen(isBlocked)}`}>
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
          hasPlayed={hasPlayed}
          onCommand={timeline.settledPlayheadMs}
          onError={onError}
          announce={timeline.announce}
          // The row writes the chosen name; the field closes without saving its own text.
          onSuggestion={loops.endRename}
          onSetEdge={(edge) => loops.setEdge(edge, timeline.settledPlayheadMs())}
          // The playhead is the view's center, so the loop's start comes to it.
          onReveal={(span) => timeline.seek(span.startMs - timeline.bounds.startMs)}
          onSwitch={timeline.settle}
          onDone={onDone}
        />
      </div>
      <MenuAtPoint
        label={menuRow ? loops.nameOf(menuRow) : ''}
        at={menuRow && menu ? menu.at : null}
        onClose={() => setMenu(null)}
        items={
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
 * Loop editing's row: the main button, which makes a loop at the playhead or deletes the selected
 * loop the playhead is in, the loop switcher, and Done. Under it, Set Start and Set End for the
 * selected loop, the loops tip, and the name suggestions while a rename is open. Times are on
 * the source timeline; `loops` is sorted by start.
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
  hasPlayed,
  onCommand,
  onError,
  announce,
  onSuggestion,
  onSetEdge,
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
  /** The recording has played on this screen, which is when the loops tip applies. */
  hasPlayed: boolean
  /**
   * Runs ahead of the main button, so it acts where the playhead shows. Returns the source time
   * the playhead settled at, where New Loop goes.
   */
  onCommand: () => number
  onError: (message: string) => void
  announce: (text: string) => void
  /** A suggestion chip was pressed for the loop being renamed, after its label was written. */
  onSuggestion: (label: string) => void
  /** Set Start or Set End was pressed, to move the selected loop's edge to the playhead. */
  onSetEdge: (edge: 'start' | 'end') => void
  /** Brings a loop the switcher stepped to under the playhead. */
  onReveal: (span: Span) => void
  /** Runs ahead of a switcher step, so it acts where the playhead shows. */
  onSwitch: () => void
  onDone: () => void
}) {
  const db = useDb()
  const reasonId = useId()
  const loopsTip = useTip('loops', { ready: hasPlayed })
  const mainRef = useRef<HTMLButtonElement>(null)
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

  const inside = loopAt(playheadMs, commands.placed)
  const deletes = inside !== null && inside.id === selected?.id
  // Inside a loop New Loop selects it, so only a loop it cannot place says why.
  // With no audio the player's own status says why, so New Loop gives no reason of its own.
  const reason = canCreate && !inside ? NEW_LOOP_REASON(result, nameById) : null
  const mainOff = !deletes && (!canCreate || (!inside && result.kind !== 'span'))

  // Decided again at the playhead the command settled, which a momentum scroll can have moved
  // out of the loop the button named.
  const pressMain = () => {
    const atMs = onCommand()
    const there = loopAt(atMs, commands.placed)
    if (there && there.id === playback.selectedId) {
      commands.remove(there.id)
      return
    }
    if (there) {
      selectAnnouncing({ rows: loops, playback, nameOf, announce }, there.id)
      return
    }
    commands.create(atMs)
  }

  const usedLabels = loops
    .filter((l) => l.id !== renamingId)
    .map((l) => l.label?.trim())
    .filter((l): l is string => !!l)
  const suggestions = renamingId ? partSuggestions(partStructure, usedLabels) : []
  const edgesOff = !selected || !canCreate

  return (
    <div data-loop-editing-row className="@container/loop-row flex flex-col gap-3">
      {/* On a phone-wide row, where the switcher would leave its loop's name only a sliver, the
          switcher takes a row of its own under the buttons. Done sits in the markup where each
          layout draws it, one copy per layout, so Tab follows the order the eye reads. */}
      <div className="grid grid-cols-[auto_minmax(0,1fr)_auto] items-center gap-2 @max-[24rem]/loop-row:grid-cols-[auto_auto] @max-[24rem]/loop-row:justify-between">
        <AttentionRing
          active={loopsTip.show && !deletes}
          repeats={FIRST_RUN_MOTION.loopPulseRepeats}
        >
          <Button
            ref={mainRef}
            variant={deletes ? 'destructive' : undefined}
            icon={deletes ? Trash2 : Plus}
            label={deletes ? DELETE_LOOP : NEW_LOOP}
            aria-disabled={mainOff}
            aria-describedby={reason ? reasonId : undefined}
            onPress={pressMain}
          />
        </AttentionRing>
        <div className="hidden @max-[24rem]/loop-row:block">
          <Button label={DONE} onPress={onDone} />
        </div>
        <div className="min-w-0 @max-[24rem]/loop-row:col-span-2">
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
        <div className="@max-[24rem]/loop-row:hidden">
          <Button label={DONE} onPress={onDone} />
        </div>
      </div>
      {/* A handle drag without the drag, as `[` and `]` are from the keyboard. */}
      <div className="flex flex-wrap items-center justify-center gap-2">
        <Button label={SET_START} aria-disabled={edgesOff} onPress={() => onSetEdge('start')} />
        <Button label={SET_END} aria-disabled={edgesOff} onPress={() => onSetEdge('end')} />
      </div>
      {/* The row's gap is the card's own margin, inside its height, so it opens with the card. */}
      <div className="-mt-3">
        <ClaimedTip name="loops" tip={loopsTip} returnFocusRef={mainRef} className="mt-3" />
      </div>
      {reason ? (
        <p id={reasonId} className="sr-only">
          {reason}
        </p>
      ) : null}
      {/* Keeps the chips' room while no rename is open, so opening one moves nothing. */}
      <div className="grid items-center">
        {suggestions.length > 0 && renamingId ? (
          <div className="[grid-area:1/1]">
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
          </div>
        ) : (
          <div aria-hidden="true" inert className="invisible [grid-area:1/1]">
            <FilterRow label={LOOP_NAME_SUGGESTIONS}>
              <Capsule label={' '} />
            </FilterRow>
          </div>
        )}
      </div>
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
 * What the main button shows at a drawn playhead (trimmed timeline, held to the recording by
 * `held`): the loop it is in and New Loop's result. Both hold while the playhead stays inside
 * the loop it was last in, so playing through a loop skips the lookups.
 */
function mainButtonKeyOf(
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
