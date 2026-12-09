import { useMemo, useRef } from 'react'
import { Button as AriaButton } from 'react-aria-components'
import { PRESS } from '../press'
import { useElementSize } from '../useElementSize'
import { useMinTargetPx } from '../useMinTargetPx'
import { loopMarks } from './loopMarks'

/** A loop as its mark draws it, on the timeline the marks span. */
export interface MarkedLoop {
  id: string
  startMs: number
  endMs: number
  name: string
  /** The loop color slot, `0` to `5`. */
  color: string
}

/**
 * A short colored mark under a whole-recording waveform for each loop, as chapter marks show in
 * a podcast player. A tap on a mark asks to repeat its loop, and a tap on the repeating loop's
 * mark asks to stop. Marks never overlap, and each has a tap area of its own reaching toward
 * its neighbors, so a tap between two marks lands on the nearer one.
 */
export function LoopMarkRow({
  loops,
  lengthMs,
  selectedId,
  onSelect,
  markName,
}: {
  loops: readonly MarkedLoop[]
  lengthMs: number
  /** The repeating loop, whose mark is drawn stronger. */
  selectedId: string | null
  /** A loop to repeat, or null to stop repeating. */
  onSelect: (id: string | null) => void
  /** A mark's accessible name, which says what a tap on it does. */
  markName: (loopName: string, repeating: boolean) => string
}) {
  const rowRef = useRef<HTMLDivElement>(null)
  const { width } = useElementSize(rowRef)
  const minTargetPx = useMinTargetPx()
  const { marks, loopById } = useMemo(
    () => ({
      marks: loopMarks({ lengthMs, widthPx: width, minTargetPx, loops }),
      loopById: new Map(loops.map((loop) => [loop.id, loop])),
    }),
    [lengthMs, width, minTargetPx, loops],
  )
  return (
    <div ref={rowRef} data-loop-marks className="relative h-5">
      {width > 0 &&
        lengthMs > 0 &&
        marks.map((mark) => {
          const loop = loopById.get(mark.id)!
          const repeating = loop.id === selectedId
          return (
            <AriaButton
              key={mark.id}
              aria-label={markName(loop.name, repeating)}
              onPress={() => onSelect(repeating ? null : loop.id)}
              data-color={loop.color}
              // The tap area reaches below the row to the device's target height; above it is the
              // waveform, which seeks.
              className={`loop-color absolute top-0 h-(--target) rounded-sm outline-offset-2 select-none ${PRESS}`}
              style={{ left: mark.targetLeftPx, width: mark.targetWidthPx }}
            >
              <span
                aria-hidden
                className={`absolute top-1 rounded-full bg-(--loop) ${repeating ? 'h-2' : 'h-1.5 opacity-75'}`}
                style={{ left: mark.markLeftPx - mark.targetLeftPx, width: mark.markWidthPx }}
              />
            </AriaButton>
          )
        })}
    </div>
  )
}
