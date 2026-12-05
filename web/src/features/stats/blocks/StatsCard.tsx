import type { LucideIcon } from 'lucide-react'
import { useId, useRef, type ReactNode } from 'react'
import type { StatsColor } from '../../../theme/tokens'
import { STATS_COLOR_VALUES } from '../measures'
import { DrawInContext, useDrawIn } from '../useDrawIn'
import { TintFill } from './TintFill'

export interface StatsCardProps {
  icon: LucideIcon
  /** The section's data color, for its icon and a headline drawn in color; neutral for none. */
  color: StatsColor | 'neutral'
  /** The section name, which also names the card's region. */
  title: string
  /** Controls trailing the title, such as Over time's measure picker. */
  controls?: ReactNode
  /** The finding: `Sunday afternoons`, `7 places`. */
  headline?: ReactNode
  /** Draws the headline in the section's color, as a measure's total. */
  headlineInColor?: boolean
  /** One line under the headline, for its unit or scope. */
  secondary?: ReactNode
  /**
   * What a screen reader announces when it changes, such as a pressed selection in the chart.
   * Leave it empty while nothing is pressed, so a hover never announces.
   */
  announcement?: string
  /** Spans both columns of a two-column page. */
  wide?: boolean
  /** The card's one chart. */
  children?: ReactNode
}

/**
 * One section of the stats page in the shared card pattern: an icon in a tinted square, the
 * section name, a headline that states the finding, one secondary line, then one chart. Use it
 * for every section from Over time down, Highlights excepted, so the page reads as one system.
 * The card draws in once, the first time it enters the view: what it holds reads the progress
 * with `useCardDrawIn`.
 */
export function StatsCard({
  icon: Icon,
  color,
  title,
  controls,
  headline,
  headlineInColor = false,
  secondary,
  announcement,
  wide = false,
  children,
}: StatsCardProps) {
  const titleId = useId()
  const colorValue = color === 'neutral' ? undefined : STATS_COLOR_VALUES[color]
  const hasReadout = headline !== undefined || secondary !== undefined
  const sectionRef = useRef<HTMLElement>(null)
  const drawIn = useDrawIn(sectionRef)
  return (
    <DrawInContext value={drawIn}>
      <section
        ref={sectionRef}
        aria-labelledby={titleId}
        className={`bg-surface flex min-w-0 flex-col gap-3 rounded-(--radius) p-4 ${wide ? 'col-span-full' : ''}`}
      >
        <div className="flex flex-wrap items-center gap-x-3 gap-y-2">
          <span
            aria-hidden
            className={`relative flex size-(--size-compact) shrink-0 items-center justify-center rounded-(--radius) ${color === 'neutral' ? 'bg-surface-raised text-secondary' : ''}`}
            style={{ color: colorValue }}
          >
            {colorValue && <TintFill color={colorValue} />}
            <Icon className="relative size-4" aria-hidden />
          </span>
          <h2 id={titleId} className="t-heading text-secondary flex-1">
            {title}
          </h2>
          {controls}
        </div>
        {hasReadout && (
          <div>
            {headline !== undefined && (
              <span
                className="t-screen-title t-num block"
                style={headlineInColor ? { color: colorValue } : undefined}
              >
                {headline}
              </span>
            )}
            {secondary !== undefined && (
              <span className="t-secondary text-secondary t-num block">{secondary}</span>
            )}
          </div>
        )}
        {announcement !== undefined && (
          <p role="status" className="sr-only">
            {announcement}
          </p>
        )}
        {children}
      </section>
    </DrawInContext>
  )
}
