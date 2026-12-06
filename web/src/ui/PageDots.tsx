import { useRef, type KeyboardEvent } from 'react'
import { TAP_AREA } from './tapArea'

/**
 * A dot per page that shows its page when pressed, for a set of pages shown one at a time. The
 * dots are one tab stop, after the WAI-ARIA carousel pattern: the arrow keys move focus between
 * them, and Enter or Space shows the focused one's page.
 */
export function PageDots<Page extends string>({
  pages,
  current,
  label,
  onShow,
}: {
  pages: readonly Page[]
  current: Page
  /** Where a page sits among the pages, as a screen reader reads its dot. */
  label: (page: Page) => string
  onShow: (page: Page) => void
}) {
  const dots = useRef<(HTMLButtonElement | null)[]>([])

  const onKeyDown = (event: KeyboardEvent) => {
    if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return
    // A modified arrow is the browser's or the system's, such as Back or select-by-word.
    if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return
    // The arrows belong to the dots here, not to whatever pages around them.
    event.preventDefault()
    event.stopPropagation()
    const focused = dots.current.findIndex((dot) => dot === document.activeElement)
    const step = event.key === 'ArrowRight' ? 1 : -1
    const target = Math.min(pages.length - 1, Math.max(0, focused + step))
    dots.current[target]?.focus()
  }

  return (
    <div className="flex" onKeyDown={onKeyDown}>
      {pages.map((page, n) => {
        const isCurrent = page === current
        return (
          <button
            key={page}
            ref={(dot) => {
              dots.current[n] = dot
            }}
            type="button"
            tabIndex={isCurrent ? 0 : -1}
            aria-label={label(page)}
            aria-current={isCurrent ? 'true' : undefined}
            onClick={() => onShow(page)}
            className={`group flex h-(--size-regular) min-w-(--size-regular) cursor-default items-center justify-center rounded-full ${TAP_AREA}`}
          >
            {/* The current dot is longer as well as darker, so it never reads by color alone. */}
            <span
              className={`h-2 rounded-full transition-[width,background-color] duration-(--dur-short) ease-(--ease) forced-colors:bg-[CanvasText] forced-colors:[forced-color-adjust:none] ${
                isCurrent
                  ? 'bg-text-primary w-5'
                  : 'bg-text-secondary group-hover:bg-text-primary w-2'
              }`}
            />
          </button>
        )
      })}
    </div>
  )
}
