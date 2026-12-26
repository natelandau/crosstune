import { useRef } from 'react'
import { Library } from 'lucide-react'
import { useMotionValueEvent } from 'motion/react'
import { STATUSES, type TuneStatus } from '../../../api/vocabulary'
import { STATUS_LABELS } from '../../../constants'
import { ErrorLine } from '../../../ui/ErrorLine'
import { PressableRow } from '../../../ui/PressableRow'
import { StatusGlyph } from '../../../ui/StatusGlyph'
import { STATUS_COLORS } from '../../../ui/statusColors'
import { CATALOG_HEADER, catalogCountsLine, TODAY, TUNES_LABEL, valueLabel } from '../copy'
import type { Counts } from '../types'
import { useDrawnValues, useFadeOnChange } from '../useDrawIn'
import { AnimatedNumber } from './AnimatedNumber'
import { StatsCard } from './StatsCard'
import { formatCount } from '../../../text/format'

const SIZE = 128
const STROKE = 14
const RADIUS = (SIZE - STROKE) / 2
const CIRCUMFERENCE = 2 * Math.PI * RADIUS
/** The space between two arcs, along the ring, so each status reads as its own shape. */
const ARC_GAP = 3

/** One arc's stroke: its dash along the ring, where it starts, and whether it shows at all. */
interface ArcStroke {
  strokeDasharray: string
  strokeDashoffset: number
  visibility: 'visible' | 'hidden'
}

/**
 * One arc per status, clockwise from the top, each as long as its share of `lengths`. With more
 * than one arc, each gives up `gap` at its ends; a lone arc closes the ring.
 */
function ringArcs(lengths: readonly number[], gap: number): ArcStroke[] {
  let start = 0
  return STATUSES.map((_, index) => {
    const length = lengths[index] ?? 0
    const shown = Math.max(0, length - gap)
    const arc: ArcStroke = {
      strokeDasharray: `${shown} ${CIRCUMFERENCE - shown}`,
      strokeDashoffset: -(start + gap / 2),
      visibility: shown > 0 ? 'visible' : 'hidden',
    }
    start += length
    return arc
  })
}

const ARC_ATTRIBUTES = {
  strokeDasharray: 'stroke-dasharray',
  strokeDashoffset: 'stroke-dashoffset',
  visibility: 'visibility',
} as const

/**
 * The ring of the three statuses with the total in its center. It sweeps clockwise from the top
 * as the card draws in, and each arc moves to its new length when the counts change.
 */
function StatusRing({ byStatus, total }: { byStatus: Record<TuneStatus, number>; total: number }) {
  const ringRef = useRef<SVGSVGElement>(null)
  const shares = STATUSES.map((status) => (total > 0 ? byStatus[status] / total : 0))
  useFadeOnChange(ringRef, shares.join(' '))
  const gap = shares.filter((share) => share > 0).length > 1 ? ARC_GAP : 0
  const lengths = useDrawnValues(shares.map((share) => share * CIRCUMFERENCE))
  // The arcs move with no render per frame: each change writes their strokes in place.
  useMotionValueEvent(lengths, 'change', (latest) => {
    const circles = ringRef.current?.querySelectorAll('[data-arc]') ?? []
    ringArcs(latest, gap).forEach((arc, index) => {
      for (const [key, attribute] of Object.entries(ARC_ATTRIBUTES)) {
        circles[index]?.setAttribute(attribute, String(arc[key as keyof ArcStroke]))
      }
    })
  })
  return (
    <div className="relative shrink-0" style={{ width: SIZE, height: SIZE }}>
      {/* The legend says each count, so the ring would say them twice. */}
      <svg
        ref={ringRef}
        aria-hidden
        width={SIZE}
        height={SIZE}
        viewBox={`0 0 ${SIZE} ${SIZE}`}
        className="-rotate-90"
      >
        <circle
          cx={SIZE / 2}
          cy={SIZE / 2}
          r={RADIUS}
          fill="none"
          stroke="var(--field)"
          strokeWidth={STROKE}
        />
        {ringArcs(lengths.get(), gap).map((arc, index) => (
          <circle
            key={STATUSES[index]}
            data-arc
            cx={SIZE / 2}
            cy={SIZE / 2}
            r={RADIUS}
            fill="none"
            stroke={STATUS_COLORS[STATUSES[index]!]}
            strokeWidth={STROKE}
            {...arc}
          />
        ))}
      </svg>
      <p className="absolute inset-0 flex flex-col items-center justify-center">
        <span className="t-screen-title t-num">
          <AnimatedNumber value={total} format={formatCount} />
        </span>
        <span className="t-secondary text-secondary">{TUNES_LABEL}</span>
      </p>
    </div>
  )
}

/**
 * Today's catalog in every period: a ring of the three statuses with the total in its center,
 * a legend row per status that opens the Catalog filtered to it, and one line of the other
 * counts. Always shown, at zero too.
 */
export function Catalog({
  counts,
  onStatus,
  error,
}: {
  counts: Counts
  onStatus: (status: TuneStatus) => void
  error: string | null
}) {
  const line = catalogCountsLine(counts)
  return (
    <StatsCard icon={Library} color="tunes_learned" title={CATALOG_HEADER} secondary={TODAY}>
      <div className="flex flex-wrap items-center gap-6">
        <StatusRing byStatus={counts} total={counts.tunes} />
        <ul className="flex min-w-0 flex-1 flex-col">
          {STATUSES.map((status) => (
            <li key={status}>
              <PressableRow
                variant="plain"
                aria-label={valueLabel(STATUS_LABELS[status], counts[status])}
                onPress={() => onStatus(status)}
                className="flex min-h-(--size-row) w-full items-center justify-between gap-2 px-2"
              >
                <StatusGlyph status={status} labelled />
                <span className="t-body t-num">{formatCount(counts[status])}</span>
              </PressableRow>
            </li>
          ))}
        </ul>
      </div>
      <ErrorLine error={error} place="inline" />
      {line && <p className="t-secondary text-secondary t-num">{line}</p>}
    </StatsCard>
  )
}
