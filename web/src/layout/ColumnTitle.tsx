import { useEffect, useLayoutEffect, useRef, type ReactNode, type Ref, type RefObject } from 'react'
import { pinnedBottom, usePane } from './pane'
import { ScreenSyncBadge } from './SyncBadge'

/**
 * A column's title as the first line of its content, in the screen title role. It scrolls with
 * the content, and tells the pane bar once it has gone under the bar, so the bar takes over.
 * `trailing` sits beside it. The phone's sync badge follows, unless `syncBadge` is false.
 * `titleRef` reaches the heading, where focus lands when a control holding it leaves the column.
 */
export function ColumnTitle({
  title,
  trailing,
  syncBadge = true,
  titleRef,
}: {
  title: string
  trailing?: ReactNode
  syncBadge?: boolean
  titleRef?: Ref<HTMLHeadingElement>
}) {
  const line = useRef<HTMLDivElement>(null)
  usePaneTitleLine(line)

  return (
    <div ref={line} data-column-title className="flex min-h-11 items-center gap-3 px-4 pb-2">
      <h1 ref={titleRef} className="t-screen-title min-w-0 truncate">
        {title}
      </h1>
      {(trailing || syncBadge) && (
        <div className="flex shrink-0 items-center gap-2">
          {trailing}
          {syncBadge && <ScreenSyncBadge />}
        </div>
      )}
    </div>
  )
}

/**
 * Makes `line` the pane's title line: the pane bar hides its own small title while the line
 * shows, and shows it once the line has scrolled under `cover`, the pinned part of the bar it
 * passes under, which is the whole bar unless given. Only an `active` line claims the bar, so a
 * page held off screen leaves it to the one on screen.
 */
// eslint-disable-next-line react-refresh/only-export-components
export function usePaneTitleLine(
  line: RefObject<HTMLElement | null>,
  active = true,
  cover?: RefObject<HTMLElement | null>,
) {
  const pane = usePane()
  const scroller = pane?.scroller
  const bar = cover ?? pane?.bar
  const setTitleOut = active ? pane?.setTitleOut : undefined

  // Claims the title before paint, so the bar never flashes the wrong title, even in a pane that
  // opens scrolled.
  useLayoutEffect(() => {
    if (!setTitleOut) return
    const target = line.current
    const root = scroller?.current
    const covered = bar?.current ? pinnedBottom(bar.current) : 0
    // Strictly above, as the observer counts a line touching the edge as still showing.
    setTitleOut(
      !!target &&
        !!root &&
        target.getBoundingClientRect().bottom < root.getBoundingClientRect().top + covered,
    )
    return () => setTitleOut(null)
  }, [line, scroller, bar, setTitleOut])

  useEffect(() => {
    const target = line.current
    const root = scroller?.current
    if (!target || !root || !setTitleOut) return
    const cover = bar?.current
    // The bar sticks over the top of the scroll, so the title is gone once it passes under it.
    let covered = -1
    let observer: IntersectionObserver | undefined
    // A margin is fixed at creation, so a bar that grows, as with a larger text size, needs a
    // new observer.
    const observe = () => {
      const next = cover ? pinnedBottom(cover) : 0
      if (next === covered) return
      covered = next
      observer?.disconnect()
      observer = new IntersectionObserver(
        ([entry]) => setTitleOut(entry ? !entry.isIntersecting : false),
        { root, rootMargin: `-${covered}px 0px 0px 0px` },
      )
      observer.observe(target)
    }
    observe()
    const sizes = new ResizeObserver(observe)
    if (cover) sizes.observe(cover)
    return () => {
      sizes.disconnect()
      observer?.disconnect()
    }
  }, [line, scroller, bar, setTitleOut])
}
