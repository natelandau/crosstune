import { cancelFrame, frame, type FrameData } from 'motion/react'
import { clamp } from '../math'

/** How close to the scroller's visible edge, in px, a dragging finger starts it scrolling. */
const AUTOSCROLL_EDGE_PX = 48
// px/ms at the very edge; slower the farther in the finger is.
const AUTOSCROLL_SPEED = 0.8
// How far in from each edge to look for a bar laid over the scroller, in steps of this size.
const OVERLAY_PROBE_STEP_PX = 4

/** Calls `step` once a frame with the ms since the last, until the returned stop is called. */
export type FrameSource = (step: (deltaMs: number) => void) => () => void

/** Motion's frame loop, which the rest of the app's motion runs on. */
export const motionFrames: FrameSource = (step) => {
  const run = ({ delta }: FrameData) => step(delta)
  frame.update(run, true)
  return () => cancelFrame(run)
}

/** The nearest box around `element` that can scroll vertically, full enough to scroll now or not. */
export function scrollBoxOf(element: Element): Element | null {
  for (let at = element.parentElement; at; at = at.parentElement) {
    if (/auto|scroll|overlay/.test(getComputedStyle(at).overflowY)) return at
  }
  return null
}

/** The nearest ancestor that scrolls vertically, or the page's own scroller. */
export function scrollerOf(element: Element): Element {
  let box = scrollBoxOf(element)
  while (box && box.scrollHeight <= box.clientHeight) box = scrollBoxOf(box)
  return box ?? document.scrollingElement ?? document.documentElement
}

/** The part of a scroller a finger can see. */
interface VisibleBand {
  top: number
  bottom: number
  scrollsAtEdges: boolean
}

/**
 * The band of the scroller a finger can see: its box within the viewport, less any bar laid
 * over its top or bottom edge, such as a tab bar or a pane bar. A bar is found by what is on
 * top at the band's edge, so no bar is named here. `scrollsAtEdges` is false when bars leave too
 * little of it for both edge zones, where every place a finger rests would scroll.
 */
function visibleBand(scroller: Element): VisibleBand {
  const page = scroller === document.scrollingElement || scroller === document.documentElement
  const rect = page
    ? { top: 0, bottom: window.innerHeight, left: 0, right: window.innerWidth }
    : scroller.getBoundingClientRect()
  let top = Math.max(rect.top, 0)
  let bottom = Math.min(rect.bottom, window.innerHeight)
  const x = (Math.max(rect.left, 0) + Math.min(rect.right, window.innerWidth)) / 2
  // Whatever is on top there belongs to a bar when it lies outside the scroller or is pinned
  // in place within it, as the page's own fixed bars are.
  const covered = (y: number) => {
    const hit = document.elementFromPoint(x, y)
    if (!hit || hit === scroller) return false
    if (!scroller.contains(hit)) return true
    for (let at: Element | null = hit; at && at !== scroller; at = at.parentElement) {
      if (/fixed|sticky/.test(getComputedStyle(at).position)) return true
    }
    return false
  }
  const uncovered = bottom - top
  while (bottom > top && covered(bottom - 1)) bottom -= OVERLAY_PROBE_STEP_PX
  while (top < bottom && covered(top + 1)) top += OVERLAY_PROBE_STEP_PX
  const shown = bottom - top
  return { top, bottom, scrollsAtEdges: shown >= uncovered || shown >= 2 * AUTOSCROLL_EDGE_PX }
}

/**
 * Scrolls what `element` sits in while a drag's pointer rests near the edge of the visible band,
 * so rows off screen are reachable. `onScroll` runs after every scroll, the wheel's included,
 * since each moves the rows under a pointer that holds still. Returns the band it measured, and
 * a function that stops it.
 */
export function startEdgeScroll(
  element: Element,
  {
    pointerY,
    onScroll,
    frames = motionFrames,
  }: {
    pointerY: () => number
    onScroll: () => void
    frames?: FrameSource
  },
): { band: VisibleBand; stop: () => void } {
  const scroller = scrollerOf(element)
  // Measured once: the bars and the scroller hold still while a finger drags.
  const band = visibleBand(scroller)
  const scrollEvents: EventTarget =
    scroller === document.scrollingElement || scroller === document.documentElement
      ? window
      : scroller
  scrollEvents.addEventListener('scroll', onScroll, { passive: true })
  // By the time since the last frame, so the speed holds however fast frames come.
  const stopFrames = frames((deltaMs) => {
    if (!band.scrollsAtEdges) return
    const y = pointerY()
    const depth =
      y < band.top + AUTOSCROLL_EDGE_PX
        ? y - (band.top + AUTOSCROLL_EDGE_PX)
        : y > band.bottom - AUTOSCROLL_EDGE_PX
          ? y - (band.bottom - AUTOSCROLL_EDGE_PX)
          : 0
    if (depth === 0) return
    const before = scroller.scrollTop
    const reach = clamp(depth / AUTOSCROLL_EDGE_PX, -1, 1)
    // At least a pixel a frame, so a finger barely inside the edge still moves the page.
    scroller.scrollTop =
      before + (Math.round(reach * AUTOSCROLL_SPEED * deltaMs) || Math.sign(reach))
    if (scroller.scrollTop !== before) onScroll()
  })
  return {
    band,
    stop: () => {
      stopFrames()
      scrollEvents.removeEventListener('scroll', onScroll)
    },
  }
}
