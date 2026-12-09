export type LoopMarksInput = {
  lengthMs: number
  widthPx: number
  minTargetPx: number
  loops: readonly { id: string; startMs: number; endMs: number }[]
}

export type LoopMark = {
  id: string
  markLeftPx: number
  markWidthPx: number
  targetLeftPx: number
  targetWidthPx: number
}

const MIN_MARK_WIDTH_PX = 4

/**
 * Places one touch target for a box `leftPx` to `leftPx + widthPx` on a timeline
 * `timelineWidthPx` wide: at least `minTargetPx` wide, centered on the box, but slid inside the
 * timeline where the box sits near an end, rather than cut short there.
 */
export function placeTarget(
  leftPx: number,
  widthPx: number,
  minTargetPx: number,
  timelineWidthPx: number,
): { leftPx: number; widthPx: number } {
  const clampToTimeline = (value: number) => Math.min(timelineWidthPx, Math.max(0, value))
  const targetWidth = Math.max(minTargetPx, widthPx)
  const center = leftPx + widthPx / 2
  const left = clampToTimeline(Math.min(center - targetWidth / 2, timelineWidthPx - targetWidth))
  return { leftPx: left, widthPx: clampToTimeline(left + targetWidth) - left }
}

/**
 * Lays loops out along a timeline so each has a visible mark and a touch target a finger can
 * hit. A mark aims for a minimum width, and a target for a minimum size, centered on its mark
 * but slid inside the timeline where the mark sits near an end. Where neighbors would
 * overlap, both stop at the midpoint between the earlier mark's natural right edge and the later
 * mark's natural left edge, and no edge starts before the right edge of anything placed earlier.
 * Marks and targets never overlap and stay inside the timeline. When loops are denser than the
 * screen allows, a mark is narrower than its minimum and a target is smaller than `minTargetPx`,
 * because non-overlap wins. Returns the loops ordered by start, then end, then id.
 */
export function loopMarks(input: LoopMarksInput): LoopMark[] {
  const { lengthMs, widthPx, minTargetPx } = input
  const pxPerMs = lengthMs > 0 ? widthPx / lengthMs : 0
  const clampToTimeline = (value: number) => Math.min(widthPx, Math.max(0, value))
  const sorted = [...input.loops].sort(
    (a, b) =>
      a.startMs - b.startMs || a.endMs - b.endMs || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0),
  )
  const marks = sorted.map((loop) => {
    const markLeft = clampToTimeline(loop.startMs * pxPerMs)
    const markWidth = Math.max(MIN_MARK_WIDTH_PX, (loop.endMs - loop.startMs) * pxPerMs)
    const markRight = clampToTimeline(loop.startMs * pxPerMs + markWidth)
    const target = placeTarget(markLeft, markWidth, minTargetPx, widthPx)
    return {
      id: loop.id,
      markLeft,
      markRight,
      targetLeft: target.leftPx,
      targetRight: target.leftPx + target.widthPx,
    }
  })
  const naturalRights = marks.map((mark) => mark.markRight)
  let placedMarkRight = 0
  let placedTargetRight = 0
  marks.forEach((current, index) => {
    const previous = marks[index - 1]
    const previousNaturalRight = naturalRights[index - 1]
    if (previous === undefined || previousNaturalRight === undefined) return
    const midpoint = (previousNaturalRight + current.markLeft) / 2
    if (midpoint > current.markLeft) {
      previous.markRight = Math.min(previous.markRight, midpoint)
      current.markLeft = midpoint
    }
    if (previous.targetRight > current.targetLeft) {
      previous.targetRight = Math.min(previous.targetRight, midpoint)
      current.targetLeft = Math.max(current.targetLeft, midpoint)
    }
    placedMarkRight = Math.max(placedMarkRight, previous.markLeft, previous.markRight)
    placedTargetRight = Math.max(placedTargetRight, previous.targetLeft, previous.targetRight)
    current.markLeft = Math.max(current.markLeft, placedMarkRight)
    current.targetLeft = Math.max(current.targetLeft, placedTargetRight)
  })
  return marks.map((mark) => ({
    id: mark.id,
    markLeftPx: mark.markLeft,
    markWidthPx: Math.max(0, mark.markRight - mark.markLeft),
    targetLeftPx: mark.targetLeft,
    targetWidthPx: Math.max(0, mark.targetRight - mark.targetLeft),
  }))
}
