import {
  createContext,
  useCallback,
  useContext,
  useMemo,
  useRef,
  useState,
  type HTMLAttributes,
  type ReactNode,
  type RefCallback,
  type RefObject,
} from 'react'
import { useElementSize } from '../ui/useElementSize'

interface PaneScope {
  scroller: RefObject<HTMLDivElement | null>
  /** The lowest pinned part of the pane's top bar: everything above its bottom edge is covered. */
  bar: RefObject<HTMLDivElement | null>
  /** The ref that sets `bar`, which also keeps a control that takes focus from scrolling under it. */
  barRef: RefCallback<HTMLDivElement>
  /** Whether the column title has scrolled away; null while the pane has no column title. */
  titleOut: boolean | null
  setTitleOut: (out: boolean | null) => void
}

const PaneContext = createContext<PaneScope | null>(null)
// Apart from the scope, so a resize re-renders only the readers of the height.
const PaneHeightContext = createContext(0)

/** The pane the caller sits in, or null outside any. */
// eslint-disable-next-line react-refresh/only-export-components
export function usePane(): PaneScope | null {
  return useContext(PaneContext)
}

/** The client height of the pane the caller sits in, zero until measured or outside any. */
// eslint-disable-next-line react-refresh/only-export-components
export function usePaneHeight(): number {
  return useContext(PaneHeightContext)
}

/**
 * One pane's own scroll container. Its pane bar and column title share it: the title reports
 * when it has scrolled away, and the bar shows the title small from then on.
 */
export function PaneScroller({
  children,
  scrollerRef,
  className = '',
  ...rest
}: HTMLAttributes<HTMLDivElement> & {
  children: ReactNode
  scrollerRef?: RefObject<HTMLDivElement | null>
}) {
  const own = useRef<HTMLDivElement>(null)
  const scroller = scrollerRef ?? own
  const bar = useRef<HTMLDivElement>(null)
  const barRef = useCallback((element: HTMLDivElement | null) => {
    if (!element) return
    bar.current = element
    // The scroller's own ref is not attached yet when the pane mounts.
    const pane = element.closest<HTMLElement>('[data-pane-scroller]')
    const measure = () => {
      pane?.style.setProperty('--pane-bar-clearance', `${pinnedBottom(element)}px`)
    }
    measure()
    const observer = new ResizeObserver(measure)
    observer.observe(element)
    return () => {
      bar.current = null
      observer.disconnect()
      pane?.style.removeProperty('--pane-bar-clearance')
    }
  }, [])
  const [titleOut, setTitleOut] = useState<boolean | null>(null)
  // Measured here, since a child's layout effect runs before this element's ref is attached.
  const { height } = useElementSize(scroller)
  const scope = useMemo(
    () => ({ scroller, bar, barRef, titleOut, setTitleOut }),
    [scroller, barRef, titleOut],
  )
  return (
    <PaneContext value={scope}>
      <PaneHeightContext value={height}>
        {/* Relative, so an absolute box inside, such as a hidden announcer, is clipped and
            scrolled by the pane instead of stretching the window. */}
        {/* Scroll padding keeps a control that takes focus clear of the pinned bar above and the
            floating phone chrome below. */}
        <div
          ref={scroller}
          data-pane-scroller
          className={`relative scroll-pt-(--pane-bar-clearance) scroll-pb-(--float-clearance) ${className}`}
          {...rest}
        >
          {children}
        </div>
      </PaneHeightContext>
    </PaneContext>
  )
}

/** How far down the pane `element`, a pinned part of its top bar, covers: its pinned top plus its height. */
// eslint-disable-next-line react-refresh/only-export-components
export function pinnedBottom(element: HTMLElement): number {
  return element.offsetHeight + (parseFloat(getComputedStyle(element).top) || 0)
}
