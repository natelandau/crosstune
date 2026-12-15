import { useRef, type ReactNode } from 'react'
import { motion, useTransform } from 'motion/react'
import { clamp } from '../../../math'
import { PressableRow } from '../../../ui/PressableRow'
import { useDrawnValues, useFadeOnChange, useTweenedValues } from '../useDrawIn'

/** What pressing a ranked row does: run a handler, or open a path in the app. */
export type RankedRowAction = { onPress: () => void } | { to: string }

export interface RankedRowProps {
  /** The leading mark: a key chip, an initial circle, or a pin. None for a plain value. */
  mark?: ReactNode
  name: string
  /** The value as shown: `14 recordings`, `2 h 40 m`. */
  value: string
  /** The bar's length against the top row's, from 0 to 1. */
  fraction: number
  /**
   * Where the bar starts along the track, from 0 to 1, for a row whose value is a range, such as
   * a speed that rose from 60% to 100%. The bar then runs from here to `fraction`.
   */
  fractionStart?: number
  /** The bar's color as a CSS value, such as a `--stats-*` or key color variable. */
  barColor: string
  /** Makes the row a button or a link. Leave unset for a row that opens nothing. */
  action?: RankedRowAction
  /**
   * What assistive technology reads in place of the row's visible text, such as
   * `Irish, 3 tunes` for a row whose value is a bare number.
   */
  label: string
}

/** The bar's share of the track: 0 to 1, and 0 for a ratio that is not a number, as 0 / 0. */
function barShare(fraction: number): number {
  return Number.isFinite(fraction) ? clamp(fraction, 0, 1) : 0
}

const LAYOUT = 'flex min-h-(--size-row) w-full items-center gap-3 px-2 text-start'

// The bar's height (`h-1.5`). A range is never shorter than this, so a range with no change, such
// as a speed that stayed at 70%, still draws a mark at its place on the track.
const RANGE_MIN_LENGTH = 'calc(var(--spacing) * 1.5)'

/**
 * One row of a ranked section: the leading mark, the name over a bar scaled to the top row, and
 * the value. Render each row of Most played, the breakdowns, Played with, and Places with it, as
 * an item of a list, so every ranked section reads the same. The bar grows as its card draws in
 * and moves to a new length when the value changes.
 */
export function RankedRow({
  mark,
  name,
  value,
  fraction,
  fractionStart,
  barColor,
  action,
  label,
}: RankedRowProps) {
  const isRange = fractionStart !== undefined
  const start = isRange ? barShare(fractionStart) : 0
  const share = Math.max(barShare(fraction), start)
  // The bar grows from its start, so a range draws in from its lower end.
  const drawn = useDrawnValues([share - start])
  const shownStart = useTweenedValues([start])
  const barWidth = useTransform(() => `${(drawn.get()[0] ?? 0) * 100}%`)
  const barStart = useTransform(() => {
    const percent = `${(shownStart.get()[0] ?? 0) * 100}%`
    // Pulls a mark at the track's end back inside the track.
    return isRange ? `min(${percent}, 100% - ${RANGE_MIN_LENGTH})` : percent
  })
  const barRef = useRef<HTMLSpanElement>(null)
  useFadeOnChange(barRef, `${start} ${share}`)
  const body = (
    <>
      {mark && <span className="flex shrink-0 items-center">{mark}</span>}
      <span className="flex min-w-0 flex-1 flex-col gap-1">
        <span className="t-body truncate">{name}</span>
        <span aria-hidden className="block h-1.5 rounded-(--radius-item)">
          <motion.span
            ref={barRef}
            className="block h-full rounded-(--radius-item)"
            style={{
              marginInlineStart: barStart,
              width: barWidth,
              minWidth: isRange ? RANGE_MIN_LENGTH : undefined,
              background: barColor,
            }}
          />
        </span>
      </span>
      <span className="t-secondary text-secondary t-num shrink-0">{value}</span>
    </>
  )
  if (!action) {
    return (
      <li className={LAYOUT}>
        <span className="sr-only">{label}</span>
        <span aria-hidden className="contents">
          {body}
        </span>
      </li>
    )
  }
  return (
    <li>
      {'to' in action ? (
        <PressableRow variant="plain" to={action.to} aria-label={label} className={LAYOUT}>
          {body}
        </PressableRow>
      ) : (
        <PressableRow
          variant="plain"
          onPress={action.onPress}
          aria-label={label}
          className={LAYOUT}
        >
          {body}
        </PressableRow>
      )}
    </li>
  )
}
