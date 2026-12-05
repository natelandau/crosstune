import { useRef, type ReactNode } from 'react'
import { Link } from 'react-router'
// eslint-disable-next-line no-restricted-imports -- Chart blocks
import { Button as AriaButton } from 'react-aria-components'
import { useCardDrawIn, useFadeOnChange, useTweenedNumber } from '../useDrawIn'
import { PRESS } from './press'

/** What pressing a ranked row does: run a handler, or open a path in the app. */
export type RankedRowAction = { label: string; onPress: () => void } | { label: string; to: string }

export interface RankedRowProps {
  /** The leading mark: a key chip, an initial circle, or a pin. None for a plain value. */
  mark?: ReactNode
  name: string
  /** The value as shown: `14 recordings`, `2 h 40 m`. */
  value: string
  /** The bar's length against the top row's, from 0 to 1. */
  fraction: number
  /** The bar's color as a CSS value, such as a `--stats-*` or key color variable. */
  barColor: string
  /** Makes the row a button or a link, named by `label`. Leave unset for a row that opens nothing. */
  action?: RankedRowAction
  /**
   * What assistive technology reads for a row with no action, in place of its visible text,
   * such as `Irish, 3 tunes` for a row whose value is a bare number.
   */
  label?: string
}

/** The bar's share of the track: 0 to 1, and 0 for a ratio that is not a number, as 0 / 0. */
function barShare(fraction: number): number {
  return Number.isFinite(fraction) ? Math.max(0, Math.min(1, fraction)) : 0
}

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
  barColor,
  action,
  label,
}: RankedRowProps) {
  const share = barShare(fraction)
  const barLength = useTweenedNumber(share) * useCardDrawIn()
  const barRef = useRef<HTMLSpanElement>(null)
  useFadeOnChange(barRef, share)
  const body = (
    <>
      {mark && <span className="flex shrink-0 items-center">{mark}</span>}
      <span className="flex min-w-0 flex-1 flex-col gap-1">
        <span className="t-body truncate">{name}</span>
        <span aria-hidden className="block h-1.5 rounded-(--radius-item)">
          <span
            ref={barRef}
            className="block h-full rounded-(--radius-item)"
            style={{ width: `${barLength * 100}%`, background: barColor }}
          />
        </span>
      </span>
      <span className="t-secondary text-secondary t-num shrink-0">{value}</span>
    </>
  )
  const layout = 'flex min-h-(--size-row) w-full items-center gap-3 px-2 text-start'
  if (!action && label === undefined) return <li className={layout}>{body}</li>
  if (!action) {
    return (
      <li className={layout}>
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
        <Link to={action.to} aria-label={action.label} className={`${layout} ${PRESS}`}>
          {body}
        </Link>
      ) : (
        <AriaButton
          aria-label={action.label}
          onPress={action.onPress}
          className={`${layout} ${PRESS}`}
        >
          {body}
        </AriaButton>
      )}
    </li>
  )
}
