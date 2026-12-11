import {
  ArrowLeftToLine,
  ArrowRightToLine,
  Repeat,
  Repeat1,
  Shuffle,
  type LucideIcon,
} from 'lucide-react'
import type { ReactElement } from 'react'

interface GlyphProps {
  className?: string
}

const FIFTEEN_FONT = "-apple-system, BlinkMacSystemFont, 'SF Pro Text', system-ui, sans-serif"

/** The arc and arrowhead of a 15-second skip, which the forward skip mirrors. */
function SkipArc() {
  return (
    <>
      <path
        d="M12 4.6A8.4 8.4 0 1 1 3.6 13"
        fill="none"
        stroke="currentColor"
        strokeWidth={2.1}
        strokeLinecap="round"
      />
      <path
        d="M14.4 2.2 12 4.6l2.4 2.4"
        fill="none"
        stroke="currentColor"
        strokeWidth={2.1}
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </>
  )
}

function SkipSeconds() {
  return (
    <text
      x="12"
      y="13"
      dy="0.36em"
      textAnchor="middle"
      fontFamily={FIFTEEN_FONT}
      fontSize={7.6}
      fontWeight={700}
      fill="currentColor"
    >
      15
    </text>
  )
}

/** Skip back 15 seconds: a counterclockwise arc around "15". */
export function SkipBack15Glyph({ className }: GlyphProps): ReactElement {
  return (
    <svg aria-hidden="true" data-glyph="skip-back-15" viewBox="0 0 24 24" className={className}>
      <SkipArc />
      <SkipSeconds />
    </svg>
  )
}

/** Skip forward 15 seconds: the back arc mirrored, around an unmirrored "15". */
export function SkipForward15Glyph({ className }: GlyphProps): ReactElement {
  return (
    <svg aria-hidden="true" data-glyph="skip-forward-15" viewBox="0 0 24 24" className={className}>
      <g transform="translate(24 0) scale(-1 1)">
        <SkipArc />
      </g>
      <SkipSeconds />
    </svg>
  )
}

// Two triangles whose tips point left.
const DOUBLE_TRIANGLE = 'M11.5 6.5 3.5 12l8 5.5zM20.5 6.5 12.5 12l8 5.5z'

function DoubleTriangle() {
  return (
    <g fill="currentColor" stroke="currentColor" strokeWidth={1.6} strokeLinejoin="round">
      <path d={DOUBLE_TRIANGLE} />
    </g>
  )
}

/** Previous tune: two triangles pointing back. */
export function PreviousTuneGlyph({ className }: GlyphProps): ReactElement {
  return (
    <svg aria-hidden="true" data-glyph="previous-tune" viewBox="0 0 24 24" className={className}>
      <DoubleTriangle />
    </svg>
  )
}

/** Next tune: the previous tune's triangles mirrored, pointing forward. */
export function NextTuneGlyph({ className }: GlyphProps): ReactElement {
  return (
    <svg aria-hidden="true" data-glyph="next-tune" viewBox="0 0 24 24" className={className}>
      <g transform="translate(24 0) scale(-1 1)">
        <DoubleTriangle />
      </g>
    </svg>
  )
}

/** Shuffle: two crossing arrows. */
export function ShuffleGlyph({ className }: GlyphProps): ReactElement {
  return <Shuffle aria-hidden="true" data-glyph="shuffle" className={className} />
}

/** Repeat: a loop of arrows, with a 1 when `mode` repeats the one tune. */
export function RepeatGlyph({
  mode,
  className,
}: GlyphProps & { mode: 'off' | 'list' | 'one' }): ReactElement {
  const Icon = mode === 'one' ? Repeat1 : Repeat
  return <Icon aria-hidden="true" data-glyph={`repeat-${mode}`} className={className} />
}

/** Trim's jump to the start handle: an arrow to a line on the left, for a transport edge's `icon`. */
export const TrimStartGlyph: LucideIcon = ArrowLeftToLine

/** Trim's jump to the end handle: an arrow to a line on the right, for a transport edge's `icon`. */
export const TrimEndGlyph: LucideIcon = ArrowRightToLine
