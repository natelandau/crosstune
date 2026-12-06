import { Plus, Trash2 } from 'lucide-react'
import { useId, useRef } from 'react'
import { useDb } from '../../db/DbProvider'
import { updateLoop } from '../../commands/loops'
import { LOOP_LIMIT, NO_ROOM } from '../../commands/messages'
import type { LocalRecordingLoop } from '../../db/types'
import { Capsule } from '../../ui/Capsule'
import { FilterRow } from '../../ui/FilterRow'
import { Button } from '../../ui/Button'
import { AttentionRing } from '../../ui/AttentionRing'
import { FIRST_RUN_MOTION } from '../../theme/motion'
import { ClaimedTip } from '../tips/ClaimedTip'
import { useTip } from '../tips/useTip'
import { loopName, partSuggestions, type Bounds, type NewLoop } from '../../domain/loopModel'
import {
  DELETE_LOOP,
  INSIDE_LOOP,
  LOOP_NAME_SUGGESTIONS,
  LOOPS_EMPTY_HINT,
  NEW_LOOP,
  SET_END,
  SET_START,
} from './practiceCopy'
import { useLoopCommands } from './useLoopCommands'
import type { LoopPlayback } from './useLoopPlayback'

/** Why New loop is off, or null when it would make a loop. */
export function NEW_LOOP_REASON(result: NewLoop, nameOf: (id: string) => string): string | null {
  switch (result.kind) {
    case 'span':
      return null
    case 'inside':
      return INSIDE_LOOP(nameOf(result.id))
    case 'noRoom':
      return NO_ROOM
    case 'atCap':
      return LOOP_LIMIT
  }
}

/**
 * The Loops mode: make a loop at the playhead, move the selected one's edges to it, or delete
 * the selected one. Times are on the source timeline; `loops` is sorted by start.
 */
export function LoopsPanel({
  recordingId,
  loops,
  playback,
  playheadMs,
  bounds,
  renamingId,
  partStructure,
  canCreate = true,
  hasPlayed = false,
  onCommand,
  onCreated,
  onError,
  announce,
  onSuggestion,
  onRemoved,
  onSetEdge,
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
  /** False while there is no audio to place a loop by, which turns New loop off. */
  canCreate?: boolean
  /** The recording has played on this screen, which is when the loops tip applies. */
  hasPlayed?: boolean
  /**
   * Runs ahead of every command, so it acts where the playhead shows. Returns the source time the
   * playhead settled at, where New loop goes.
   */
  onCommand?: () => number | void
  onCreated: (id: string) => void
  onError: (message: string) => void
  announce: (text: string) => void
  /** A suggestion chip was pressed for the loop being renamed, after its label was written. */
  onSuggestion?: (label: string) => void
  /** Delete loop was pressed and the selected loop is on its way out. */
  onRemoved?: () => void
  /** Set start or Set end was pressed, to move the selected loop's edge to the playhead. */
  onSetEdge?: (edge: 'start' | 'end') => void
}) {
  const db = useDb()
  const reasonId = useId()
  const loopsTip = useTip('loops', { ready: hasPlayed })
  const newLoopRef = useRef<HTMLButtonElement>(null)
  const commands = useLoopCommands({
    recordingId,
    loops,
    playback,
    playheadMs,
    bounds,
    announce,
    onCreated,
    onError,
  })
  const { result, selected, create, report } = commands
  const nameOf = (row: LocalRecordingLoop) =>
    loopName(row.label ?? null, row.start_ms, bounds.startMs)
  const nameById = (id: string) => {
    const row = loops.find((l) => l.id === id)
    return row ? nameOf(row) : ''
  }

  // With no audio the player's own status says why, so New loop gives no reason of its own.
  const reason = canCreate ? NEW_LOOP_REASON(result, nameById) : null
  const remove = () => {
    onCommand?.()
    commands.remove()
    onRemoved?.()
  }

  const usedLabels = loops
    .filter((l) => l.id !== renamingId)
    .map((l) => l.label?.trim())
    .filter((l): l is string => !!l)
  const suggestions = renamingId ? partSuggestions(partStructure, usedLabels) : []
  const showHint = loops.length === 0 && canCreate && reason === null
  const edgesOff = !selected || !canCreate

  return (
    <div data-loops-panel className="flex flex-col gap-3">
      <div className="flex items-center justify-center gap-2">
        <AttentionRing active={loopsTip.show} repeats={FIRST_RUN_MOTION.loopPulseRepeats}>
          <Button
            ref={newLoopRef}
            icon={Plus}
            label={NEW_LOOP}
            aria-disabled={!canCreate || result.kind !== 'span'}
            onPress={() => {
              create(onCommand?.() ?? undefined)
            }}
            aria-describedby={reason ? reasonId : undefined}
          />
        </AttentionRing>
        <Button
          variant="destructive"
          icon={Trash2}
          label={DELETE_LOOP}
          aria-disabled={!selected}
          onPress={remove}
        />
      </div>
      {onSetEdge ? (
        // A handle drag without the drag, as `[` and `]` are from the keyboard.
        <div data-loop-edges className="flex items-center justify-center gap-2">
          <Button label={SET_START} aria-disabled={edgesOff} onPress={() => onSetEdge('start')} />
          <Button label={SET_END} aria-disabled={edgesOff} onPress={() => onSetEdge('end')} />
        </div>
      ) : null}
      {/* The panel's gap is the card's own margin, inside its height, so it opens with the card. */}
      <div className="-mt-3">
        <ClaimedTip name="loops" tip={loopsTip} returnFocusRef={newLoopRef} className="mt-3" />
      </div>
      {reason ? (
        <p id={reasonId} className="sr-only">
          {reason}
        </p>
      ) : null}
      {/* The hint and the chips never show together, so they share one cell, which keeps the
          room of the taller even while neither shows. */}
      <div className="grid items-center">
        <p
          aria-hidden={showHint ? undefined : 'true'}
          className={`t-secondary text-secondary m-0 text-center [grid-area:1/1] ${showHint ? '' : 'invisible'}`}
        >
          {LOOPS_EMPTY_HINT}
        </p>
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
                    onSuggestion?.(label)
                  }}
                />
              ))}
            </FilterRow>
          </div>
        ) : (
          <div aria-hidden="true" inert className="invisible [grid-area:1/1]">
            <FilterRow label={LOOP_NAME_SUGGESTIONS}>
              <Capsule label={'\u00a0'} />
            </FilterRow>
          </div>
        )}
      </div>
    </div>
  )
}
