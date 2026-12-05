import { useRef } from 'react'
import { Library } from 'lucide-react'
// eslint-disable-next-line no-restricted-imports -- Chart blocks
import { Button as AriaButton } from 'react-aria-components'
import { STATUSES, type TuneStatus } from '../../../api/vocabulary'
import { STATUS_LABELS } from '../../../constants'
import { ErrorLine } from '../../../ui/ErrorLine'
import { StatusGlyph } from '../../../ui/StatusGlyph'
import { CATALOG_HEADER, catalogCountsLine, TODAY, TUNES_LABEL, valueLabel } from '../copy'
import type { Counts } from '../types'
import { useCardDrawIn, useFadeOnChange, useTweenedValues } from '../useDrawIn'
import { AnimatedNumber } from './AnimatedNumber'
import { PRESS } from './press'
import { StatsCard } from './StatsCard'

const RING_COLORS: Record<TuneStatus, string> = {
  known: 'var(--status-known)',
  learning: 'var(--status-learning)',
  want_to_learn: 'var(--status-unknown)',
}

const SIZE = 128
const STROKE = 14
const RADIUS = (SIZE - STROKE) / 2
const CIRCUMFERENCE = 2 * Math.PI * RADIUS
/** The space between two arcs, along the ring, so each status reads as its own shape. */
const ARC_GAP = 3

/**
 * One arc per status, clockwise from the top, each as long as its share of `lengths`. With more
 * than one arc, each gives up `gap` at its ends; a lone arc closes the ring.
 */
function ringArcs(lengths: readonly number[], gap: number) {
  let start = 0
  return STATUSES.map((status, index) => {
    const length = lengths[index] ?? 0
    const arc = { status, length: Math.max(0, length - gap), start: start + gap / 2 }
    start += length
    return arc
  })
}

const formatCount = (count: number) => count.toLocaleString('en-US')

/**
 * The ring of the three statuses with the total in its center. It sweeps clockwise from the top
 * as the card draws in, and each arc moves to its new length when the counts change.
 */
function StatusRing({ byStatus, total }: { byStatus: Record<TuneStatus, number>; total: number }) {
  const drawIn = useCardDrawIn()
  const ringRef = useRef<SVGSVGElement>(null)
  const shares = STATUSES.map((status) => (total > 0 ? byStatus[status] / total : 0))
  useFadeOnChange(ringRef, shares.join(' '))
  const lengths = useTweenedValues(shares.map((share) => share * CIRCUMFERENCE)).map(
    (length) => length * drawIn,
  )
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
        {ringArcs(lengths, shares.filter((share) => share > 0).length > 1 ? ARC_GAP : 0).map(
          ({ status, length, start }) =>
            length > 0 && (
              <circle
                key={status}
                cx={SIZE / 2}
                cy={SIZE / 2}
                r={RADIUS}
                fill="none"
                stroke={RING_COLORS[status]}
                strokeWidth={STROKE}
                strokeDasharray={`${length} ${CIRCUMFERENCE - length}`}
                strokeDashoffset={-start}
              />
            ),
        )}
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
  const byStatus: Record<TuneStatus, number> = {
    known: counts.known,
    learning: counts.learning,
    want_to_learn: counts.want_to_learn,
  }
  const line = catalogCountsLine(counts)
  return (
    <StatsCard icon={Library} color="tunes_learned" title={CATALOG_HEADER} secondary={TODAY}>
      <div className="flex flex-wrap items-center gap-6">
        <StatusRing byStatus={byStatus} total={counts.tunes} />
        <ul className="flex min-w-0 flex-1 flex-col">
          {STATUSES.map((status) => (
            <li key={status}>
              <AriaButton
                aria-label={valueLabel(STATUS_LABELS[status], byStatus[status])}
                onPress={() => onStatus(status)}
                className={`flex min-h-(--size-row) w-full items-center justify-between gap-2 px-2 ${PRESS}`}
              >
                <StatusGlyph status={status} labelled />
                <span className="t-body t-num">{byStatus[status].toLocaleString('en-US')}</span>
              </AriaButton>
            </li>
          ))}
        </ul>
      </div>
      <ErrorLine error={error} place="inline" />
      {line && <p className="t-secondary text-secondary t-num">{line}</p>}
    </StatsCard>
  )
}
