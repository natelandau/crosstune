import { ChevronLeft } from 'lucide-react'
import { useLayoutEffect, useRef, useState, type ReactNode } from 'react'
import { Link } from 'react-router'
import { useLeaveTo } from './backHistory'
import { useFrame } from '../platform/frame'
import { usePane, usePinnedBarClearance } from './pane'
import { InBar } from '../ui/inBar'
import { TAP_AREA } from '../ui/tapArea'
import { watchLayout } from '../ui/useElementSize'

/**
 * The bar over one pane: a leading control, the pane's title small once its column title has
 * scrolled away, and the pane's buttons trailing. It sticks to the top of the pane's scroll.
 */
export function PaneBar({
  title,
  compactTitle,
  titleAlways = false,
  leading,
  trailing,
  bare = false,
}: {
  title?: string
  /** Shown instead of `title` when the sides leave too little room for it. */
  compactTitle?: string
  /** Shows the title whatever the column title does, for a title no column repeats. */
  titleAlways?: boolean
  leading?: ReactNode
  trailing?: ReactNode
  /** Draws the row alone, for a phone root bar that holds it. */
  bare?: boolean
}) {
  const pane = usePane()
  const leadingRef = useRef<HTMLDivElement>(null)
  const trailingRef = useRef<HTMLDivElement>(null)
  const fullRef = useRef<HTMLSpanElement>(null)
  const [fits, setFits] = useState(true)
  const [leadingRoom, setLeadingRoom] = useState<number>()
  const compact = compactTitle !== undefined
  usePinnedBarClearance(pane?.bar, !bare)

  // The title's track grows only to its own content, so the room it could have is measured
  // from the bar less both sides at their natural widths. The leading side may take all the
  // room the trailing side leaves, so a long back label shrinks instead of widening the pane.
  useLayoutEffect(() => {
    const lead = leadingRef.current
    const trail = trailingRef.current
    const bar = lead?.closest<HTMLElement>('[data-pane-bar], [data-root-row]')
    if (!lead || !trail || !bar) return
    const measure = () => {
      const style = getComputedStyle(bar)
      const sides =
        bar.clientWidth -
        parseFloat(style.paddingInlineStart) -
        parseFloat(style.paddingInlineEnd) -
        2 * parseFloat(style.columnGap) -
        trail.offsetWidth
      setLeadingRoom(Math.max(0, sides))
      const full = fullRef.current
      if (full) setFits(full.scrollWidth <= sides - lead.offsetWidth)
    }
    measure()
    return watchLayout([bar, lead, trail], measure)
  }, [compact, title])

  // Without a column title nothing else shows the title, so the bar carries it.
  const titleShown = titleAlways || pane?.titleOut !== false
  const compacted = compact && !fits
  // Each side keeps at least its controls' width, so a side wider than half the bar pushes the
  // title over and truncates it instead of drawing over it.
  return (
    <div
      ref={bare ? undefined : pane?.bar}
      data-pane-bar={bare ? undefined : true}
      data-root-row={bare ? true : undefined}
      className={`grid grid-cols-[minmax(max-content,1fr)_minmax(0,auto)_minmax(max-content,1fr)] items-center gap-2 px-2 ${bare ? 'h-11' : 'bg-page sticky top-0 z-10 min-h-11'}`}
    >
      <div className="flex min-w-0 items-center justify-start">
        <div
          ref={leadingRef}
          className="flex min-w-0 items-center"
          style={{ maxWidth: leadingRoom }}
        >
          <InBar value>{leading}</InBar>
        </div>
      </div>
      {title ? (
        <span
          data-pane-title
          aria-hidden={titleShown ? undefined : true}
          className={`t-heading truncate transition-opacity duration-(--dur-short) ease-(--ease) ${titleShown ? 'opacity-100' : 'opacity-0'}`}
        >
          {compacted ? (
            // The short form is for the eye; a reader still hears the whole title.
            <>
              <span aria-hidden>{compactTitle}</span>
              <span className="sr-only">{title}</span>
            </>
          ) : (
            title
          )}
        </span>
      ) : (
        <span />
      )}
      <div className="flex min-w-0 items-center justify-end">
        <div ref={trailingRef} className="flex items-center gap-1">
          <InBar value>{trailing}</InBar>
        </div>
      </div>
      {compact && title && (
        // Zero wide so it never widens the pane; its scroll width is the title's natural width.
        // The words are drawn from an attribute so no second copy of the title is in the text.
        <span
          ref={fullRef}
          aria-hidden
          data-title={title}
          className="t-heading invisible absolute start-0 top-0 w-0 overflow-hidden whitespace-nowrap after:content-[attr(data-title)]"
        />
      )}
    </div>
  )
}

/**
 * Back to a pushed page's parent on phone and split, named for the parent. It walks history
 * when the entry behind is the parent, so Back stays Back; after a deep link or a refresh
 * nothing is behind, and it replaces the page with its parent instead. Wide shows the parent
 * beside the page, so there it renders nothing unless `onWide` says the parent is not.
 */
export function BackLink({
  to,
  label,
  onWide = false,
}: {
  to: string
  label: string
  /** Shows on wide too, for a parent that is not beside the page. */
  onWide?: boolean
}) {
  const frame = useFrame()
  const leave = useLeaveTo()
  if (frame === 'wide' && !onWide) return null
  return (
    <Link
      to={to}
      className={`t-body text-primary flex min-h-(--size-regular) min-w-0 items-center gap-1 pe-2 ${TAP_AREA}`}
      onClick={(event) => {
        if (event.defaultPrevented || event.button !== 0) return
        if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
        event.preventDefault()
        leave(to)
      }}
    >
      <ChevronLeft className="size-6 shrink-0" data-motion="back" aria-hidden />
      {/* Shrinks to an ellipsis before the bar would push anything off screen. */}
      <span className="truncate">{label}</span>
    </Link>
  )
}
