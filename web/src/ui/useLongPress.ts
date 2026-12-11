import {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  type PointerEvent as ReactPointerEvent,
} from 'react'
import { tap } from '../platform/haptics'
import { useLatest } from './useLatest'

// A menu that opens on the hold waits for a still release after it, so movement after the
// hold can become a reorder drag.
export const LONG_PRESS_MS = 500
/** A press that moves this far or less, in px, is still held still. */
export const LONG_PRESS_SLOP_PX = 10
/** For a surface a long press acts on: the hold must not select text or raise the browser's own menu. */
export const LONG_PRESS_SURFACE = 'select-none [-webkit-touch-callout:none]'

/** One finger's press, from the time it lands until it lifts or is cancelled. */
export interface LongPress {
  readonly pointerId: number
  /** Where the press landed. */
  readonly x: number
  readonly y: number
  /** Whether the press was held still for the long-press time. A caller may clear it. */
  held: boolean
}

interface LongPressCallbacks<P extends LongPress> {
  /** The press was held still for the long-press time; the haptic has played. */
  onHold?: (press: P) => void
  /**
   * The finger moved. `away` says it has left the slop, which ends any hold still to come.
   * Every move comes here, so a drag the hold began can follow the finger.
   */
  onMove?: (press: P, event: PointerEvent, away: boolean) => void
  /**
   * The finger lifted. Runs in the capture phase, before React Aria's own release listener
   * sees the lift, and the press ends right after.
   */
  onLift: (press: P, event: PointerEvent) => void
  /** The browser cancelled the pointer, so no lift follows. The press ends right after. */
  onCancel?: (press: P) => void
  /** The press ended in any way: lifted, cancelled, replaced by a new one, or unmounted. */
  onEnd?: (press: P) => void
}

/**
 * Tracks a touch or pen press for a long press: a hold timer that a move past the slop stops,
 * and the window listeners that follow the finger after it leaves the surface. Use it for a
 * surface whose hold opens a menu, so every such surface times and judges a hold alike. The
 * caller decides which presses to `begin`, and `P` carries any fields of its own gesture.
 */
export function useLongPress<P extends LongPress = LongPress>(
  callbacks: LongPressCallbacks<P>,
  {
    blocksNativeDrag = false,
  }: {
    /** Stops a browser's own drag during the press, as a hold on draggable content can start. */
    blocksNativeDrag?: boolean
  } = {},
) {
  const press = useRef<P | null>(null)
  const holdTimer = useRef<ReturnType<typeof setTimeout> | null>(null)
  const stopListening = useRef<(() => void) | null>(null)
  const callbacksRef = useLatest(callbacks)

  const end = useCallback(() => {
    const current = press.current
    if (holdTimer.current) clearTimeout(holdTimer.current)
    holdTimer.current = null
    if (current) callbacksRef.current.onEnd?.(current)
    press.current = null
    stopListening.current?.()
    stopListening.current = null
  }, [callbacksRef])

  useEffect(() => end, [end])

  /**
   * Starts tracking `event`'s press, ending any earlier one, and returns it. `holds` false
   * tracks the press with no hold timer.
   */
  const begin = useCallback(
    (event: ReactPointerEvent, fields: Omit<P, keyof LongPress>, holds: boolean): P => {
      end()
      const current = {
        ...fields,
        pointerId: event.pointerId,
        x: event.clientX,
        y: event.clientY,
        held: false,
      } as P
      press.current = current
      if (holds) {
        holdTimer.current = setTimeout(() => {
          holdTimer.current = null
          current.held = true
          tap()
          callbacksRef.current.onHold?.(current)
        }, LONG_PRESS_MS)
      }
      const ours = (e: PointerEvent) => e.pointerId === current.pointerId && e.isPrimary
      const onMove = (e: PointerEvent) => {
        if (!ours(e)) return
        const away = Math.hypot(e.clientX - current.x, e.clientY - current.y) > LONG_PRESS_SLOP_PX
        // A finger that moves is not holding.
        if (away && holdTimer.current) {
          clearTimeout(holdTimer.current)
          holdTimer.current = null
        }
        callbacksRef.current.onMove?.(current, e, away)
      }
      // Capture, so the lift is judged before React Aria's own release listener sees it.
      const onUp = (e: PointerEvent) => {
        if (!ours(e)) return
        callbacksRef.current.onLift(current, e)
        end()
      }
      const onCancel = (e: PointerEvent) => {
        if (!ours(e)) return
        callbacksRef.current.onCancel?.(current)
        end()
      }
      const onDragStart = (e: DragEvent) => {
        e.preventDefault()
        e.stopPropagation()
      }
      // On the window, since the finger can leave the surface before it lifts.
      window.addEventListener('pointermove', onMove)
      window.addEventListener('pointerup', onUp, true)
      window.addEventListener('pointercancel', onCancel)
      if (blocksNativeDrag) window.addEventListener('dragstart', onDragStart, true)
      stopListening.current = () => {
        window.removeEventListener('pointermove', onMove)
        window.removeEventListener('pointerup', onUp, true)
        window.removeEventListener('pointercancel', onCancel)
        window.removeEventListener('dragstart', onDragStart, true)
      }
      return current
    },
    [end, callbacksRef, blocksNativeDrag],
  )

  return useMemo(
    () => ({
      begin,
      end,
      /** The press under way, or null. */
      current: () => press.current,
    }),
    [begin, end],
  )
}
