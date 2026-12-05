import type { LucideIcon } from 'lucide-react'
import type { StatsColor } from '../../../theme/tokens'
import { STATS_COLOR_VALUES, STATS_TINT_VALUES } from '../measures'

const SIZES = {
  /** A card's section icon. */
  card: { square: 'size-(--size-compact) rounded-(--radius)', icon: 'size-4' },
  /** A tile's or a highlight's smaller icon. */
  small: { square: 'size-6 rounded-(--radius-inner)', icon: 'size-3.5' },
} as const

/**
 * An icon in its data color on a square of that color's tint, so every stats icon reads alike.
 * A neutral icon sits on the raised fill. Pass `tinted={false}` for an icon on a card that
 * already carries the tint, where a second one would darken the square.
 */
export function IconSquare({
  icon: Icon,
  color,
  size,
  tinted = true,
}: {
  icon: LucideIcon
  color: StatsColor | 'neutral'
  size: keyof typeof SIZES
  tinted?: boolean
}) {
  const neutral = color === 'neutral'
  return (
    <span
      aria-hidden
      className={`flex shrink-0 items-center justify-center ${SIZES[size].square} ${neutral ? 'bg-surface-raised text-secondary' : ''}`}
      style={
        neutral
          ? undefined
          : {
              color: STATS_COLOR_VALUES[color],
              background: tinted ? STATS_TINT_VALUES[color] : undefined,
            }
      }
    >
      <Icon className={SIZES[size].icon} aria-hidden />
    </span>
  )
}
