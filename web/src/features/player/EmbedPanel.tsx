import { useLayoutEffect, useRef, useState, type CSSProperties } from 'react'
import { flushSync } from 'react-dom'
import type { Embed } from './embed'
import { EmbedBox } from './EmbedHost'

/** The share of the pane an embed may take, so the page above it stays in view. */
const EMBED_SHARE = 0.4

/**
 * Room for a provider's player, growing up out of the now-playing bar, which the embed host
 * places the player over. It never takes more than `EMBED_SHARE` of the pane the bar docks in.
 */
export function EmbedPanel({
  embed,
  title,
  stopped,
}: {
  embed: Embed
  title: string
  stopped: boolean
}) {
  const ref = useRef<HTMLDivElement>(null)
  const [cap, setCap] = useState<number | null>(null)

  // The pane is whatever holds the slot the bar docks in, which changes with the frame. The
  // slot can take the bar a commit after the panel mounts, so until a pane is found the
  // panel watches its own box, which changes as it lands in a slot. Only the pane is watched
  // after that, since the cap resizes the panel and never the pane.
  useLayoutEffect(() => {
    const element = ref.current
    if (!element) return
    let pane: Element | null = null
    const measure = (apply: (cap: number) => void) => {
      const slot = element.closest('[data-now-playing]')
      // A floating slot sits in a layer over the pane, so the pane is what the layer covers.
      const next =
        (slot?.hasAttribute('data-floating')
          ? slot.closest('[data-float-pane]')
          : slot?.parentElement) ?? null
      if (next !== pane) {
        observer.unobserve(pane ?? element)
        pane = next
        observer.observe(pane ?? element)
      }
      if (pane) apply(Math.floor(pane.clientHeight * EMBED_SHARE))
    }
    // Flushed, so the capped height is what first paints after the panel lands.
    const observer = new ResizeObserver(() => measure((next) => flushSync(() => setCap(next))))
    const onResize = () => measure(setCap)
    measure(setCap)
    if (!pane) observer.observe(element)
    window.addEventListener('resize', onResize)
    return () => {
      observer.disconnect()
      window.removeEventListener('resize', onResize)
    }
  }, [])

  return (
    <div
      ref={ref}
      data-embed
      className="px-3 pt-2 [&>[data-embed-box]]:max-h-(--embed-cap)"
      style={cap === null ? undefined : ({ '--embed-cap': `${cap}px` } as CSSProperties)}
    >
      <EmbedBox embed={embed} title={title} layer="page" stopped={stopped} />
    </div>
  )
}
