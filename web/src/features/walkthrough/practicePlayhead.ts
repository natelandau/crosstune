import type { ShareSpan } from './shareSpan'

/**
 * The drawn playhead's place over time, as a share of the waveform from 0 to 1. It moves at a
 * steady rate from where it was last placed, wrapping at the end of the waveform, or inside
 * `loop` while one repeats. Plain data, so a drawing reads its place from any clock reading.
 */
export interface PracticePlayhead {
  /** The clock reading, in ms, at which it stood at `anchorShare`. */
  anchorMs: number
  anchorShare: number
  /** How much of the waveform the playhead crosses each ms. */
  sharePerMs: number
  loop: ShareSpan | null
}

/** A playhead standing at `share`, which `movePlayhead` sets going. */
export function stillPlayhead(share: number): PracticePlayhead {
  return { anchorMs: 0, anchorShare: share, sharePerMs: 0, loop: null }
}

/** Where `playhead` stands at the clock reading `nowMs`. */
export function playheadShare(playhead: PracticePlayhead, nowMs: number): number {
  const { anchorMs, anchorShare, sharePerMs, loop } = playhead
  const traveled = anchorShare + sharePerMs * Math.max(0, nowMs - anchorMs)
  if (loop === null || loop.end <= loop.start) return traveled % 1
  return loop.start + ((traveled - loop.start) % (loop.end - loop.start))
}

/**
 * The playhead from `nowMs` on: it keeps its place, moving at `speedPercent` of a pass every
 * `sweepMs`. A loop that does not hold its place moves it to the loop's start.
 */
export function movePlayhead(
  playhead: PracticePlayhead,
  {
    nowMs,
    speedPercent,
    sweepMs,
    loop,
  }: { nowMs: number; speedPercent: number; sweepMs: number; loop: ShareSpan | null },
): PracticePlayhead {
  const current = playheadShare(playhead, nowMs)
  const holdsPlace = loop === null || (current >= loop.start && current <= loop.end)
  return {
    anchorMs: nowMs,
    anchorShare: holdsPlace ? current : loop.start,
    sharePerMs: speedPercent / 100 / sweepMs,
    loop,
  }
}
