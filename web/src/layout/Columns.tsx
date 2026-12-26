import {
  createContext,
  useCallback,
  Suspense,
  useContext,
  useId,
  useLayoutEffect,
  useRef,
  useState,
  type KeyboardEvent,
  type PointerEvent,
  type ReactNode,
} from 'react'
import { useStampedDensity } from '../platform/density'
import { useFrame } from '../platform/frame'
import { useLocation } from 'react-router'
import { NowPlayingSlot } from './NowPlayingSlot'
import { PaneScroller } from './pane'
import { focusPaneTarget, isFocusLost } from '../ui/paneFocus'
import { ShownScope } from '../ui/ShownScope'
import {
  clampColumnWidth,
  COLUMN_MAX,
  COLUMN_MIN,
  readColumnWidth,
  settleColumnWidth,
} from './listColumnWidth'

export const COLUMN_WIDTH = 'Column width'

const STEP = 16

/** The content column sits at the inline start, so in a right-to-left page the arrows flip. */
const inlineSign = (element: Element) => (getComputedStyle(element).direction === 'rtl' ? -1 : 1)

/**
 * The wide frame's content column and its detail column. Wide shows both, with `detail ?? empty`
 * filling the detail column. Phone and split show one pane: `detail` while it is present, else
 * `list`. The list stays mounted while hidden, so its scroll, selection, and focus survive a
 * push and every frame change.
 *
 * A layout whose wide detail column has content of its own, such as a map, gives it as `backdrop`.
 * It stays mounted, hidden and inert, while a page is over it. With `isBesideOnPhone` it
 * also shows beside the list off wide, until a page opens over both.
 *
 * The columns own the landmarks: the detail is the page's one main, named `detailLabel`, and
 * the list is a region named `listLabel`, or the main itself while it is the only pane.
 */
export function Columns({
  list,
  detail,
  empty,
  backdrop,
  listLabel,
  detailLabel,
}: {
  list: ReactNode
  detail: ReactNode | null
  empty: ReactNode
  /** `isShown` false keeps it mounted and shows `empty`, such as while a map is not chosen. */
  backdrop?: { content: ReactNode; isShown: boolean; isBesideOnPhone?: boolean }
  listLabel: string
  detailLabel: string
}) {
  const frame = useFrame()
  const wide = frame === 'wide'
  // Off wide, the backdrop has its place only while it shows. A page open over it keeps it mounted.
  const hasBackdrop =
    backdrop !== undefined && (wide || (backdrop.isShown && backdrop.isBesideOnPhone === true))
  const backdropShown = hasBackdrop && detail == null && backdrop.isShown
  const isNarrowPair = !wide && backdropShown
  const listShown = wide || detail == null
  const detailShown = wide || detail != null || isNarrowPair
  const detailAlone = !wide && detail != null
  const { pathname } = useLocation()
  const [width, setWidth] = useState(readColumnWidth)
  const listId = useId()
  const listRef = useRef<HTMLDivElement>(null)
  const detailRef = useRef<HTMLDivElement>(null)
  const detailColumnRef = useRef<HTMLDivElement>(null)
  const pageRef = useRef<HTMLElement>(null)
  const lastFocus = useRef<HTMLElement | null>(null)

  // Chromium and WebKit keep a hidden scroller's offset, so only focus needs putting back,
  // when the pane that held it has gone.
  useLayoutEffect(() => {
    const scroller = listRef.current
    if (!listShown || !scroller) return
    const focused = lastFocus.current
    const stranded =
      isFocusLost() || (!wide && detailColumnRef.current?.contains(document.activeElement))
    if (stranded && focused?.isConnected && scroller.contains(focused)) {
      focused.focus({ preventScroll: true })
    }
  }, [listShown, wide])

  // A page closed over the backdrop gives focus back to the row it was opened from.
  useLayoutEffect(() => {
    const focused = lastFocus.current
    if (!backdropShown || !isFocusLost()) return
    if (focused?.isConnected && listRef.current?.contains(focused)) {
      focused.focus({ preventScroll: true })
    }
  }, [backdropShown])

  // A pushed page hides the list, and focus would fall to the body with it; it lands on the
  // page instead, at its title when it has one.
  useLayoutEffect(() => {
    const page = pageRef.current
    if (!detailAlone || !page) return
    const active = document.activeElement
    if (!isFocusLost() && !listRef.current?.contains(active)) return
    focusPaneTarget(page.querySelector('h1') ?? page)
  }, [detailAlone])

  // Another page in the detail starts at its top. A page that holds the one before it while
  // the next reads names the page it shows, so the scroll resets only when that one changes.
  const shownPage = useRef<string | null>(null)
  // Called from the page's own layout effect, so the reset lands in the commit that shows the
  // page, before a view transition captures it.
  const showPage = useCallback((page: string | null) => {
    if (page !== null && page !== shownPage.current && detailRef.current) {
      detailRef.current.scrollTop = 0
    }
    shownPage.current = page
  }, [])
  useLayoutEffect(() => {
    if (shownPage.current === null && detailRef.current) detailRef.current.scrollTop = 0
  }, [pathname])

  return (
    <div data-columns className="group/columns flex h-full min-h-0 flex-col">
      <div className="flex min-h-0 flex-1">
        <PaneScroller
          scrollerRef={listRef}
          id={listId}
          data-column="list"
          hidden={!listShown}
          inert={!listShown}
          style={wide ? { width } : undefined}
          className={`min-h-0 overflow-y-auto pb-(--float-clearance) ${wide ? 'shrink-0' : isNarrowPair ? 'border-border w-[46%] min-w-72 shrink-0 border-e pl-[env(safe-area-inset-left)]' : 'min-w-0 flex-1'}`}
          onFocus={(event) => {
            lastFocus.current = event.target
          }}
        >
          {/* The role changes in place, so the list keeps its state when a page pushes. */}
          <section role={detailShown ? undefined : 'main'} aria-label={listLabel}>
            <ShownScope shown={listShown}>{list}</ShownScope>
          </section>
        </PaneScroller>
        {wide && (
          <ColumnSeparator
            width={width}
            controls={listId}
            onResize={setWidth}
            onSettle={(next) => {
              setWidth(next)
              settleColumnWidth(next)
            }}
          />
        )}
        <div
          ref={detailColumnRef}
          data-column="detail"
          hidden={!detailShown}
          className="flex min-h-0 min-w-0 flex-1 flex-col"
        >
          <PaneScroller
            scrollerRef={detailRef}
            className="min-h-0 flex-1 overflow-y-auto pb-(--float-clearance)"
          >
            <main ref={pageRef} aria-label={detailLabel} data-pane-focus className="min-h-full">
              {hasBackdrop && (
                <div
                  hidden={!backdropShown}
                  inert={!backdropShown}
                  className="absolute inset-0 overflow-hidden"
                >
                  {backdrop.content}
                </div>
              )}
              {/* Already shown when a page opens, so a page that waits to read holds the one
                  before it in place rather than blanking the column. */}
              <DetailPageContext value={showPage}>
                <Suspense fallback={null}>
                  {wide && !backdropShown ? (detail ?? empty) : detail}
                </Suspense>
              </DetailPageContext>
            </main>
          </PaneScroller>
          {wide && <NowPlayingSlot priority={1} />}
        </div>
      </div>
      {frame === 'split' && <NowPlayingSlot priority={1} />}
    </div>
  )
}

const DetailPageContext = createContext<((page: string | null) => void) | null>(null)

/**
 * Names the page the detail column shows, for a page that keeps showing one while the address
 * already names the next, so the column's scroll resets when `page` changes rather than the
 * address.
 */
// eslint-disable-next-line react-refresh/only-export-components
export function useDetailPage(page: string) {
  const setPage = useContext(DetailPageContext)
  useLayoutEffect(() => {
    setPage?.(page)
  }, [setPage, page])
  useLayoutEffect(() => () => setPage?.(null), [setPage])
}

/**
 * The handle between the columns. React Aria has no splitter, so this follows the ARIA window
 * splitter pattern: the arrows step, Home and End jump to the bounds, and a drag resizes.
 */
function ColumnSeparator({
  width,
  controls,
  onResize,
  onSettle,
}: {
  width: number
  controls: string
  onResize: (width: number) => void
  onSettle: (width: number) => void
}) {
  // A finger gets a full target centered on the hairline. A pointer's reach stays on the
  // detail side, clear of the list's scrollbar at its trailing edge.
  // While the detail's bar has a leading control, the reach starts under the bar. The bar's own
  // z-index cannot be relied on: a view transition's name on the page traps it below the handle.
  const density = useStampedDensity()
  const drag = useRef<{ x: number; width: number; sign: number; last: number } | null>(null)

  const onKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    const sign = inlineSign(event.currentTarget)
    const next = {
      ArrowLeft: width - STEP * sign,
      ArrowRight: width + STEP * sign,
      Home: COLUMN_MIN,
      End: COLUMN_MAX,
    }[event.key]
    if (next === undefined) return
    event.preventDefault()
    onSettle(clampColumnWidth(next))
  }

  const onPointerDown = (event: PointerEvent<HTMLDivElement>) => {
    if (event.button !== 0) return
    drag.current = { x: event.clientX, width, sign: inlineSign(event.currentTarget), last: width }
    event.currentTarget.dataset.dragging = ''
    try {
      event.currentTarget.setPointerCapture(event.pointerId)
    } catch {
      // A pointer the browser no longer tracks cannot be captured; the drag still follows it.
    }
  }

  const onPointerMove = (event: PointerEvent<HTMLDivElement>) => {
    const start = drag.current
    if (!start) return
    start.last = clampColumnWidth(start.width + (event.clientX - start.x) * start.sign)
    onResize(start.last)
  }

  const endDrag = (event: PointerEvent<HTMLDivElement>) => {
    const start = drag.current
    if (!start) return
    drag.current = null
    delete event.currentTarget.dataset.dragging
    onSettle(start.last)
  }

  return (
    <div
      role="separator"
      tabIndex={0}
      aria-label={COLUMN_WIDTH}
      aria-orientation="vertical"
      aria-valuenow={width}
      aria-valuemin={COLUMN_MIN}
      aria-valuemax={COLUMN_MAX}
      aria-controls={controls}
      onKeyDown={onKeyDown}
      onPointerDown={onPointerDown}
      onPointerMove={onPointerMove}
      onPointerUp={endDrag}
      onPointerCancel={endDrag}
      className={`group bg-border relative z-10 w-px shrink-0 cursor-col-resize touch-none before:absolute before:inset-y-0 before:content-[''] group-has-[[data-column=detail]_[data-bar-leading]:not(:empty)]/columns:before:top-11 ${
        density === 'touch'
          ? 'before:start-[calc(0.5px-var(--target)/2)] before:w-(--target)'
          : 'before:start-0 before:w-[24px]'
      }`}
    >
      {/* The pointer hit area lies wholly in the detail column, clear of the scrollbar at the
          content column's edge. */}
      {/* Wider than the hairline, so the handle shows it can be dragged under the pointer and
          while it is. */}
      <span
        aria-hidden
        className="bg-accent pointer-events-none absolute inset-y-0 -start-px w-[3px] opacity-0 transition-opacity duration-(--dur-short) ease-(--ease) group-hover:opacity-40 group-data-[dragging]:opacity-100"
      />
    </div>
  )
}
