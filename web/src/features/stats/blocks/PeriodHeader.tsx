import { ChevronLeft, ChevronRight } from 'lucide-react'
import { useId } from 'react'
import { Capsule } from '../../../ui/Capsule'
import { IconButton } from '../../../ui/IconButton'
import {
  ALL_TIME,
  NEXT_YEAR,
  periodHeaderLabel,
  PREVIOUS_YEAR,
  summaryLead,
  summarySentence,
} from '../copy'
import type { MeasureValues, Period, StatsOverview } from '../types'

/**
 * The period switcher: the range label, the year between its arrows, the All time toggle, and
 * the summary sentence. An arrow with no year beyond it, and both arrows in All time, are dimmed
 * and do nothing.
 */
export function PeriodHeader({
  period,
  overview,
  totals,
  today,
  onStepYear,
  onToggleAllTime,
}: {
  period: Period
  overview: StatsOverview
  totals: MeasureValues
  /** The local date the page opened on, `YYYY-MM-DD`. */
  today: string
  onStepYear: (delta: -1 | 1) => void
  onToggleAllTime: () => void
}) {
  const yearId = useId()
  const allTime = period.kind === 'all_time'
  const index = allTime ? -1 : overview.years.indexOf(period.year)
  const hasPrevious = index > 0
  const hasNext = index !== -1 && index < overview.years.length - 1
  const sentence = summarySentence({
    lead: summaryLead(period, overview.first_month, today),
    added: totals.tunes_added,
    learned: overview.uses_learning ? totals.tunes_learned : null,
    recordings: totals.recordings,
  })
  return (
    <section aria-labelledby={yearId} className="flex flex-col gap-2">
      <div className="flex items-end justify-between gap-3">
        <div className="min-w-0">
          <p className="t-caption text-secondary">
            {periodHeaderLabel(period, today, overview.first_month)}
          </p>
          <div className="flex items-center gap-1">
            <IconButton
              icon={ChevronLeft}
              label={PREVIOUS_YEAR}
              aria-disabled={!hasPrevious}
              onPress={() => onStepYear(-1)}
            />
            <span id={yearId} className="t-timer t-num font-bold">
              {allTime ? ALL_TIME : period.year}
            </span>
            <IconButton
              icon={ChevronRight}
              label={NEXT_YEAR}
              aria-disabled={!hasNext}
              onPress={() => onStepYear(1)}
            />
          </div>
        </div>
        <Capsule label={ALL_TIME} isSelected={allTime} onChange={onToggleAllTime} />
      </div>
      <p className="t-heading text-secondary t-num">{sentence}</p>
    </section>
  )
}
