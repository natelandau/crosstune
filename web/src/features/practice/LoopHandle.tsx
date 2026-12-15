import { useIsPresent } from 'motion/react'
import {
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
  type KeyboardEvent,
  type TransitionEvent,
  type PointerEvent,
  type RefObject,
} from 'react'
import { clamp } from '../../math'
import { formatDuration } from '../../text/format'
import { resizeSpan, snapMs, type Bounds, type Draft, type Span } from '../../domain/loopModel'
import { msAtX, xOfMs, type ZoomedViewSource } from './practiceZoom'
import { RangeEdge } from '../../ui/RangeHandles'
import { useAutoPan } from './useAutoPan'
import { capturePointer, dragTravel } from '../../platform/pointer'
import { tap } from '../../platform/haptics'
import { useLatest } from '../../ui/useLatest'
import { keyStep, useStepCommit } from '../../ui/keySteps'
import { NUDGE_LARGE_MS, NUDGE_MS } from './panel'

export const LOOP_START = 'Loop start'
export const LOOP_END = 'Loop end'

/** `B part start, 0:58`, a handle's place on the trimmed timeline. */
function HANDLE_TEXT(name: string, edge: 'start' | 'end', trimmedMs: number): string {
  return `${name} ${edge}, ${formatDuration(trimmedMs)}`
}

/** The handle's own move along the timeline, not a transition inside it or of another property. */
const isSettle = (event: TransitionEvent<HTMLDivElement>) =>
  event.target === event.currentTarget && event.propertyName === 'left'

/**
 * One edge of the selected loop on the zoomed waveform: a slider a pointer drags and the
 * arrows nudge. Either way the loop is written once, when the drag or the key lets go.
 */
export function LoopHandle({
  edge,
  id,
  name,
  color,
  span,
  zoomedView,
  bounds,
  playheadMs,
  surface,
  onDraft,
  onCommit,
  onPan,
  onReveal,
  onTap,
  pinches,
  label,
  valueText,
  minLengthMs,
}: {
  edge: 'start' | 'end'
  id: string
  name: string
  color: number
  /** The loop as shown, a draft ahead of its row included. */
  span: Span
  zoomedView: ZoomedViewSource
  /** The free span around the loop on the source timeline, which the edge never leaves. */
  bounds: Bounds
  /** Where the playhead is drawn, on the source timeline. */
  playheadMs: () => number
  /** The element the view's pixels are measured from. */
  surface: RefObject<HTMLDivElement | null>
  /** A draft while the handle moves; null when a drag ends without a write. */
  onDraft: (draft: Draft | null) => void
  onCommit: (draft: Draft) => void
  onPan: (deltaMs: number) => void
  /** Brings a handle the keyboard reached from outside the view into it. */
  onReveal: (sourceMs: number) => void
  /**
   * A press that let go without moving, `x` px from the surface's left edge. The target reaches
   * past the loop's edge, so a tap on it is a tap on the waveform there.
   */
  onTap: (x: number) => void
  /** Counts pinches; a drag that gave way to one puts the loop back and writes nothing. */
  pinches: RefObject<number>
  /** The accessible name, in place of the loop edge's. */
  label?: string
  /** The value as read out, from the trimmed time, in place of the loop edge's. */
  valueText?: (trimmedMs: number) => string
  /** The shortest the span may get, in place of a loop's minimum. */
  minLengthMs?: number
}) {
  const latestRef = useLatest(span)
  const press = useRef<{
    pointerId: number
    startX: number
    span: Span
    moved: boolean
    lastX: number
    alt: boolean
    pinch: number
    /** The target the edge rests on, so the snap buzzes once as it takes hold, not each move. */
    snappedTo: number | null
  } | null>(null)
  // Whether the drag rests on a snap target, so an app can settle the handle onto it. Kept
  // until a settling transition ends, so letting go mid-settle does not cut it short.
  const [snapped, setSnapped] = useState(false)
  const settling = useRef(false)
  const unsnap = () => {
    if (!settling.current) setSnapped(false)
  }
  const settled = () => {
    settling.current = false
    if (!press.current) setSnapped(false)
  }

  const ms = span[edge === 'start' ? 'startMs' : 'endMs']
  const trimStartMs = zoomedView.trimStartMs
  const handle = useRef<HTMLDivElement>(null)
  const inView = () => {
    const view = zoomedView.view()
    const x = xOfMs(view, ms)
    return x >= 0 && x <= view.widthPx
  }
  // The view moves every frame while playing, so the handle follows it outside React.
  useLayoutEffect(() => {
    const place = () => {
      const element = handle.current
      if (!element) return
      const view = zoomedView.view()
      const x = xOfMs(view, ms)
      const shows = x >= 0 && x <= view.widthPx
      element.style.left = `${clamp(x, 0, view.widthPx)}px`
      element.style.opacity = shows ? '' : '0'
      element.style.pointerEvents = shows ? '' : 'none'
    }
    place()
    return zoomedView.subscribe(place)
  }, [zoomedView, ms])

  const localX = (clientX: number) => clientX - (surface.current?.getBoundingClientRect().left ?? 0)

  /** Moves the edge to the pointer, snapped to the playhead unless Alt or Option is held. */
  const dragTo = (clientX: number) => {
    const pressed = press.current
    if (!pressed) return
    const view = zoomedView.view()
    const raw = msAtX(view, localX(clientX))
    const targets = pressed.alt
      ? [bounds.startMs, bounds.endMs]
      : [playheadMs(), bounds.startMs, bounds.endMs]
    const to = snapMs(raw, targets, 1000 / view.pxPerS)
    const snappedTo = to !== raw ? to : null
    if (snappedTo !== null && snappedTo !== pressed.snappedTo) tap()
    pressed.snappedTo = snappedTo
    setSnapped(snappedTo !== null)
    const next = resizeSpan(pressed.span, edge, Math.round(to), bounds, minLengthMs)
    latestRef.current = next
    onDraft({ id, ...next })
    autoPan.track(localX(clientX))
  }
  const autoPan = useAutoPan({
    view: zoomedView.view,
    onPan,
    follow: () => {
      if (press.current) dragTo(press.current.lastX)
    },
  })

  const nudges = useStepCommit(() => onCommit({ id, ...latestRef.current }))
  const onKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    const by = keyStep(event, NUDGE_MS, NUDGE_LARGE_MS)
    if (by === null) return
    event.preventDefault()
    const current = latestRef.current
    const at = edge === 'start' ? current.startMs : current.endMs
    const next = resizeSpan(current, edge, at + by, bounds, minLengthMs)
    latestRef.current = next
    nudges.stepped()
    onDraft({ id, ...next })
    onReveal(edge === 'start' ? next.startMs : next.endMs)
  }

  /** Drops the drag in progress: its draft goes, and a later lift writes nothing. */
  const endDrag = () => {
    const pressed = press.current
    if (!pressed) return
    press.current = null
    autoPan.stop()
    unsnap()
    const element = handle.current
    if (element?.hasPointerCapture(pressed.pointerId)) {
      element.releasePointerCapture(pressed.pointerId)
    }
    if (pressed.moved) onDraft(null)
  }

  const cancel = (event: PointerEvent<HTMLDivElement>) => {
    if (press.current?.pointerId === event.pointerId) endDrag()
  }

  // Leaving loop mode mid-drag (Escape, Done, or Loops) takes the handle away while the pointer
  // can still be down, so the drag ends here.
  const endDragRef = useLatest(endDrag)
  const isPresent = useIsPresent()
  useEffect(() => {
    if (!isPresent) endDragRef.current()
  }, [isPresent, endDragRef])
  useEffect(() => () => endDragRef.current(), [endDragRef])

  const finish = (event: PointerEvent<HTMLDivElement>) => {
    const pressed = press.current
    if (!pressed || pressed.pointerId !== event.pointerId) return
    press.current = null
    autoPan.stop()
    unsnap()
    if (!pressed.moved) {
      if (pinches.current === pressed.pinch) onTap(localX(event.clientX))
      return
    }
    if (pinches.current === pressed.pinch) onCommit({ id, ...latestRef.current })
    else onDraft(null)
  }

  return (
    <RangeEdge
      ref={handle}
      edge={edge}
      color={color}
      role="slider"
      tabIndex={0}
      aria-label={label ?? (edge === 'start' ? LOOP_START : LOOP_END)}
      aria-valuemin={bounds.startMs - trimStartMs}
      aria-valuemax={bounds.endMs - trimStartMs}
      aria-valuenow={ms - trimStartMs}
      aria-valuetext={
        valueText ? valueText(ms - trimStartMs) : HANDLE_TEXT(name, edge, ms - trimStartMs)
      }
      data-snapped={snapped || undefined}
      onTransitionRun={(event) => {
        if (isSettle(event)) settling.current = true
      }}
      onTransitionEnd={(event) => {
        if (isSettle(event)) settled()
      }}
      onTransitionCancel={(event) => {
        if (isSettle(event)) settled()
      }}
      // Off the view the edge stays reachable by keyboard.
      onFocus={() => {
        if (!inView()) onReveal(ms)
      }}
      onBlur={nudges.onBlur}
      onKeyDown={onKeyDown}
      onKeyUp={nudges.onKeyUp}
      onPointerDown={(event) => {
        if (event.pointerType === 'mouse' && event.button !== 0) return
        event.stopPropagation()
        capturePointer(event.currentTarget, event.pointerId)
        press.current = {
          pointerId: event.pointerId,
          startX: event.clientX,
          span: latestRef.current,
          moved: false,
          lastX: event.clientX,
          alt: event.altKey,
          pinch: pinches.current,
          snappedTo: null,
        }
      }}
      onPointerMove={(event) => {
        const pressed = press.current
        if (!pressed || pressed.pointerId !== event.pointerId) return
        event.stopPropagation()
        if (dragTravel(pressed, event.clientX) === null) return
        pressed.moved = true
        pressed.lastX = event.clientX
        pressed.alt = event.altKey
        dragTo(event.clientX)
      }}
      onPointerUp={finish}
      onPointerCancel={cancel}
      // After a pointerup the press is already gone, so only a capture taken away mid-drag lands.
      onLostPointerCapture={cancel}
    />
  )
}
