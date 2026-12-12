import {
  useCallback,
  useContext,
  useId,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from 'react'
import { createPortal } from 'react-dom'
import { embedSize, type Embed } from './embed'
import {
  EmbedHostContext,
  type EmbedHost,
  type EmbedLayer,
  type EmbedReservation,
} from './embedHostContext'
import { EmbedFrame } from './EmbedFrame'
import { usePlayer } from './usePlayer'

interface Reservation extends EmbedReservation {
  /**
   * The box's ancestors that clip it, innermost first; null until the box is on the page. Read
   * again when the box moves.
   */
  clips: readonly Element[] | null
}

// How many frames the box holds still before the host stops following it frame by frame.
const SETTLED_FRAMES = 10

/** The ancestors of `box` whose overflow clips it. */
function clippingAncestors(box: HTMLElement): Element[] {
  const clips: Element[] = []
  for (let at = box.parentElement; at && at !== document.body; at = at.parentElement) {
    const { overflowX, overflowY } = getComputedStyle(at)
    if (overflowX !== 'visible' || overflowY !== 'visible') clips.push(at)
  }
  return clips
}

interface Placement {
  /** The part of the box that shows, in the window. */
  clip: { left: number; top: number; width: number; height: number }
  /** The box itself, from the clip's corner. */
  box: { left: number; top: number; width: number; height: number }
}

function placementOf(reservation: Reservation): Placement | null {
  const { box } = reservation
  if (!box.isConnected) return null
  // The bar's slot changes with the frame, taking the box under other ancestors.
  let { clips } = reservation
  if (!clips || !clips.every((clip) => clip.contains(box))) {
    clips = clippingAncestors(box)
    reservation.clips = clips
  }
  const rect = box.getBoundingClientRect()
  if (rect.width === 0 || rect.height === 0) return null
  let left = rect.left
  let top = rect.top
  let right = rect.right
  let bottom = rect.bottom
  for (const clip of clips) {
    const edge = clip.getBoundingClientRect()
    left = Math.max(left, edge.left)
    top = Math.max(top, edge.top)
    right = Math.min(right, edge.right)
    bottom = Math.min(bottom, edge.bottom)
  }
  if (right <= left || bottom <= top) return null
  return {
    clip: { left, top, width: right - left, height: bottom - top },
    box: { left: rect.left - left, top: rect.top - top, width: rect.width, height: rect.height },
  }
}

function samePlacement(a: Placement | null, b: Placement | null): boolean {
  if (a === null || b === null) return a === b
  const keys = ['left', 'top', 'width', 'height'] as const
  return keys.every((key) => a.clip[key] === b.clip[key] && a.box[key] === b.box[key])
}

/**
 * Holds the one frame a playing link's embed runs in, on a layer over the page, and places it
 * over the box the newest mounted `EmbedBox` reserves: the bar's, or a sheet's above it. Moving a
 * frame between parents reloads it, which would restart what plays, so the frame never moves in
 * the document; only its place on the screen follows the box. Mount it once, above the bar and
 * every sheet that shows the embed.
 */
export function EmbedHostProvider({ children }: { children: ReactNode }) {
  const reservations = useRef<Reservation[]>([])
  const [shown, setShown] = useState<Reservation | null>(null)
  const layerRef = useRef<HTMLDivElement>(null)
  const frameRef = useRef<HTMLDivElement>(null)
  const layerId = useId()

  // Set on the elements as the box is reserved, before the sheet that holds it hides what lies
  // outside it: a sheet's frame must stay reachable and in its reading order.
  const mark = useCallback(
    (top: Reservation | null) => {
      const layer = layerRef.current
      if (!layer) return
      for (const { box } of reservations.current) {
        if (box === top?.box) box.setAttribute('aria-owns', layerId)
        else box.removeAttribute('aria-owns')
      }
      layer.dataset.layer = top?.layer ?? 'page'
      if (top?.layer === 'overlay') {
        // A layer of its own, so the sheet's modal neither hides it nor takes back its focus.
        layer.setAttribute('data-react-aria-top-layer', 'true')
        layer.inert = false
        layer.removeAttribute('aria-hidden')
      } else {
        layer.removeAttribute('data-react-aria-top-layer')
      }
    },
    [layerId],
  )

  const reserve = useCallback<EmbedHost['reserve']>(
    (asked) => {
      const reservation: Reservation = { ...asked, clips: null }
      reservations.current = [...reservations.current, reservation]
      mark(reservation)
      setShown(reservation)
      return () => {
        reservations.current = reservations.current.filter((held) => held !== reservation)
        const top = reservations.current.at(-1) ?? null
        mark(top)
        setShown(top)
      }
    },
    [mark],
  )

  const followRef = useRef<() => void>(() => {})
  const follow = useCallback(() => followRef.current(), [])

  // Places the frame when the layout changes (a resize, a scroll, a change to the content around
  // the box, a box reserved or released) and follows it frame by frame only while something
  // animates it, such as a sheet that rises or is dragged and calls `follow`, until it holds still.
  useLayoutEffect(() => {
    const layer = layerRef.current
    const frame = frameRef.current
    if (!shown || !layer || !frame) return
    let last: Placement | null | undefined
    let observed: readonly Element[] = []
    const observer = new ResizeObserver(() => start())
    // Content that changes above the box moves it without resizing it or anything that clips
    // it. The innermost clip is the box's scroll container, which holds that content.
    const mutations = new MutationObserver(() => check())
    let container: Element | null = null
    /** Places the frame over the newest box; true when it moved. */
    const place = (): boolean => {
      const top = reservations.current.at(-1)
      const next = top ? placementOf(top) : null
      const watched = top ? [top.box, ...(top.clips ?? [])] : []
      if (watched.some((element, index) => element !== observed[index])) {
        observer.disconnect()
        for (const element of watched) observer.observe(element)
        observed = watched
      }
      const scroller = top?.clips?.[0] ?? null
      if (scroller !== container) {
        mutations.disconnect()
        if (scroller) {
          mutations.observe(scroller, { subtree: true, childList: true, characterData: true })
        }
        container = scroller
      }
      if (last !== undefined && samePlacement(last, next)) return false
      last = next
      layer.style.visibility = next ? 'visible' : 'hidden'
      if (!next) return true
      Object.assign(layer.style, {
        left: `${next.clip.left}px`,
        top: `${next.clip.top}px`,
        width: `${next.clip.width}px`,
        height: `${next.clip.height}px`,
      })
      Object.assign(frame.style, {
        left: `${next.box.left}px`,
        top: `${next.box.top}px`,
        width: `${next.box.width}px`,
        height: `${next.box.height}px`,
      })
      return true
    }
    let request = 0
    let still = 0
    const step = () => {
      request = 0
      still = place() ? 0 : still + 1
      if (still < SETTLED_FRAMES) request = requestAnimationFrame(step)
    }
    const start = () => {
      still = 0
      if (request === 0) request = requestAnimationFrame(step)
    }
    /** Places the frame once on the next frame, and follows on only if the box moved. */
    const check = () => {
      if (request !== 0) return
      still = SETTLED_FRAMES - 1
      request = requestAnimationFrame(step)
    }
    followRef.current = start
    place()
    start()
    // A font that loads rewraps text and changes nothing in the document.
    document.fonts.addEventListener('loadingdone', check)
    window.addEventListener('resize', start)
    // Captured, so a scroll in any pane wakes it.
    document.addEventListener('scroll', start, { capture: true, passive: true })
    return () => {
      cancelAnimationFrame(request)
      observer.disconnect()
      mutations.disconnect()
      followRef.current = () => {}
      document.fonts.removeEventListener('loadingdone', check)
      window.removeEventListener('resize', start)
      document.removeEventListener('scroll', start, { capture: true })
    }
  }, [shown])

  const host = useMemo<EmbedHost>(() => ({ reserve, follow }), [reserve, follow])

  return (
    <EmbedHostContext value={host}>
      {children}
      {createPortal(
        <div
          ref={layerRef}
          id={layerId}
          data-embed-host
          // Over the page, under its sheets and popovers, which mount after it; over a sheet
          // while one holds the box.
          className="fixed overflow-hidden data-[layer=overlay]:z-[55]"
        >
          {shown && (
            <div ref={frameRef} className="absolute">
              <EmbedFrame embed={shown.embed} title={shown.title} fill />
            </div>
          )}
        </div>,
        document.body,
      )}
    </EmbedHostContext>
  )
}

/**
 * Reserves room for a playing link's embed where it shows, the bar or a sheet, and has the
 * host place the one frame over it. The newest box mounted wins. A stopped link keeps its room
 * with no frame, so the layout holds still until it plays again.
 */
export function EmbedBox({
  embed,
  title,
  layer,
  className = '',
}: {
  embed: Embed
  title: string
  layer: EmbedLayer
  className?: string
}) {
  const stopped = usePlayer().linkStopped
  const reserve = useContext(EmbedHostContext)?.reserve
  const ref = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    const box = ref.current
    if (!reserve || !box || stopped) return
    return reserve({ box, embed, title, layer })
  }, [reserve, embed, title, layer, stopped])
  const size = embedSize(embed)
  return (
    <div
      ref={ref}
      data-embed-box
      className={`${size.widthClass} ${className}`}
      style={{ height: size.heightPx }}
    />
  )
}
