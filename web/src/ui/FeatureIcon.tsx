import type { LucideIcon } from 'lucide-react'

const SIZE = {
  small: { tile: 'size-7', icon: 'size-4' },
  large: { tile: 'size-8', icon: 'size-5' },
  /** Leads a whole page. */
  'extra-large': { tile: 'size-14', icon: 'size-7' },
} as const

/** An icon in a tinted tile, leading a row or a page that describes one feature or one choice. */
export function FeatureIcon({ icon: Icon, size }: { icon: LucideIcon; size: keyof typeof SIZE }) {
  return (
    <span
      className={`bg-tint text-secondary grid shrink-0 place-items-center rounded-(--radius) ${SIZE[size].tile}`}
      aria-hidden
    >
      <Icon className={SIZE[size].icon} />
    </span>
  )
}
