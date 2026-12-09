import { ChevronLeft, ChevronRight } from 'lucide-react'
import type { LocalRecordingLoop } from '../../db/types'
import { rowSpan, steppedLoop, type Span } from '../../domain/loopModel'
import { NEXT_LOOP, NO_LOOP, PREVIOUS_LOOP } from './practiceCopy'
import { selectAnnouncing } from './selectAnnouncing'
import { IconButton } from '../../ui/IconButton'
import type { LoopPlayback } from './useLoopPlayback'

/**
 * The selected loop's name between Previous and Next, which step through the loops in timeline
 * order and No loop. With no loops it is hidden but keeps its room, so a first loop never moves
 * the controls around it. Times are on the source timeline; `loops` is sorted by start.
 */
export function LoopSwitcher({
  loops,
  playback,
  nameOf,
  disabled = false,
  onCommand,
  onReveal,
  announce,
}: {
  loops: readonly LocalRecordingLoop[]
  playback: LoopPlayback
  /** A loop's name as practice shows it. */
  nameOf: (row: LocalRecordingLoop) => string
  /** Turns both arrows off, such as while the audio is not loaded. */
  disabled?: boolean
  /** Runs ahead of a step, so it acts where the playhead shows. */
  onCommand: () => void
  /** Asks practice to bring a stepped-to loop's start under the playhead. */
  onReveal: (span: Span) => void
  announce: (text: string) => void
}) {
  const empty = loops.length === 0
  const selectedRow = loops.find((loop) => loop.id === playback.selectedId)

  const step = (direction: 'previous' | 'next') => {
    onCommand()
    const id = steppedLoop(direction, loops, playback.selectedId)
    const row = selectAnnouncing({ rows: loops, playback, nameOf, announce }, id)
    if (row) onReveal(rowSpan(row))
    else announce(NO_LOOP)
  }

  return (
    <div
      data-loop-switcher
      inert={empty}
      aria-hidden={empty ? 'true' : undefined}
      className={`flex min-w-0 items-center justify-center gap-1 ${empty ? 'invisible' : ''}`}
    >
      <IconButton
        icon={ChevronLeft}
        label={PREVIOUS_LOOP}
        aria-disabled={disabled}
        onPress={() => step('previous')}
      />
      {/* A long name wraps between words. */}
      <span className="t-secondary max-w-48 min-w-20 overflow-x-hidden text-center text-ellipsis">
        {selectedRow ? nameOf(selectedRow) : NO_LOOP}
      </span>
      <IconButton
        icon={ChevronRight}
        label={NEXT_LOOP}
        aria-disabled={disabled}
        onPress={() => step('next')}
      />
    </div>
  )
}
