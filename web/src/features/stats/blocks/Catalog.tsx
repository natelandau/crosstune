import { Library } from 'lucide-react'
// eslint-disable-next-line no-restricted-imports -- Chart blocks
import { Button as AriaButton } from 'react-aria-components'
import { STATUSES, type TuneStatus } from '../../../api/vocabulary'
import { STATUS_LABELS } from '../../../constants'
import { ErrorLine } from '../../../ui/ErrorLine'
import { StatusGlyph } from '../../../ui/StatusGlyph'
import { CATALOG_HEADER, catalogCountsLine, TODAY, TUNES_LABEL, valueLabel } from '../copy'
import type { Counts } from '../types'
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

/** One arc per status with any tunes, clockwise from the top, each as long as its share. */
function ringArcs(byStatus: Record<TuneStatus, number>, total: number) {
  let start = 0
  return STATUSES.filter((status) => byStatus[status] > 0).map((status) => {
    const length = (byStatus[status] / total) * CIRCUMFERENCE
    const arc = { status, length, start }
    start += length
    return arc
  })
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
        <div className="relative shrink-0" style={{ width: SIZE, height: SIZE }}>
          {/* The legend says each count, so the ring would say them twice. */}
          <svg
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
            {counts.tunes > 0 &&
              ringArcs(byStatus, counts.tunes).map(({ status, length, start }) => (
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
              ))}
          </svg>
          <p className="absolute inset-0 flex flex-col items-center justify-center">
            <span className="t-screen-title t-num">{counts.tunes.toLocaleString('en-US')}</span>
            <span className="t-secondary text-secondary">{TUNES_LABEL}</span>
          </p>
        </div>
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
