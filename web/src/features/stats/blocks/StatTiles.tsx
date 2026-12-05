import { useId, useRef } from 'react'
// eslint-disable-next-line no-restricted-imports -- Chart blocks
import { ToggleButton as AriaToggleButton } from 'react-aria-components'
import {
  changeLine,
  FIRST_YEAR,
  MEASURE_LABELS,
  measureValue,
  NOT_RECORDED_VALUE,
  notRecordedBefore,
  sinceLabel,
} from '../copy'
import { monotonePath } from '../sparkline'
import { MEASURE_ICONS, measureTotal, shownMeasures, STATS_COLOR_VALUES } from '../measures'
import type { Measure, PeriodStats, StatsOverview } from '../types'
import { PRESS } from '../../../ui/press'
import { useDrawIn, useFadeOnChange, useTweenedValues } from '../useDrawIn'
import { AnimatedNumber } from './AnimatedNumber'
import { TintFill } from './TintFill'

const SPARK_WIDTH = 120
const SPARK_HEIGHT = 36

interface TileText {
  /** The total, which counts up; null for a period before tracking, which shows a dash. */
  total: number | null
  /** The change line, its note, or null for none. */
  note: string | null
}

function tileText(
  measure: Measure,
  stats: PeriodStats,
  overview: StatsOverview,
  today: string,
): TileText {
  const total = measureTotal(stats.totals, measure)
  if (total === null) {
    return {
      total: null,
      note: overview.tracking_start ? notRecordedBefore(overview.tracking_start) : null,
    }
  }
  // With no play events at all, time playing is 0 with no note.
  if (measure === 'time_playing' && overview.tracking_start === null) {
    return { total, note: null }
  }
  if (stats.period.kind === 'all_time') {
    return { total, note: sinceLabel(overview.first_month ?? today.slice(0, 7)) }
  }
  const previous = stats.previous ? measureTotal(stats.previous, measure) : null
  return {
    total,
    note:
      previous === null ? FIRST_YEAR : changeLine(measure, total, previous, stats.period.year - 1),
  }
}

/**
 * The period's four measures as tiles, in the Measures order, each with its value, sparkline,
 * and change from the year before. Pressing a tile shows its measure in Over time; the shown
 * measure's tile carries a ring in its color. Tunes learned shows only to a musician who uses
 * learning. The tiles draw in together, the first time they enter the view.
 */
export function StatTiles({
  stats,
  overview,
  today,
  measure,
  onSelectMeasure,
}: {
  stats: PeriodStats
  overview: StatsOverview
  today: string
  measure: Measure
  onSelectMeasure: (measure: Measure) => void
}) {
  const listRef = useRef<HTMLUListElement>(null)
  const drawIn = useDrawIn(listRef)
  return (
    <ul ref={listRef} className="grid grid-cols-2 gap-2 @xl:grid-cols-4">
      {shownMeasures(overview.uses_learning).map((tileMeasure) => (
        <li key={tileMeasure} className="min-w-0">
          <Tile
            measure={tileMeasure}
            text={tileText(tileMeasure, stats, overview, today)}
            series={stats.series.map((point) => measureTotal(point.values, tileMeasure) ?? 0)}
            selected={tileMeasure === measure}
            drawIn={drawIn}
            onSelect={() => onSelectMeasure(tileMeasure)}
          />
        </li>
      ))}
    </ul>
  )
}

function Tile({
  measure,
  text,
  series,
  selected,
  drawIn,
  onSelect,
}: {
  measure: Measure
  text: TileText
  series: readonly number[]
  selected: boolean
  drawIn: number
  onSelect: () => void
}) {
  const labelId = useId()
  const valueId = useId()
  const noteId = useId()
  const Icon = MEASURE_ICONS[measure]
  const color = STATS_COLOR_VALUES[measure]
  const { line, area } = monotonePath(useTweenedValues(series), SPARK_WIDTH, SPARK_HEIGHT)
  const sparkRef = useRef<SVGSVGElement>(null)
  useFadeOnChange(sparkRef, series.join(' '))
  return (
    <AriaToggleButton
      isSelected={selected}
      // A tile always selects its measure; pressing the selected tile keeps it.
      onChange={onSelect}
      aria-labelledby={[labelId, valueId, text.note ? noteId : null].filter(Boolean).join(' ')}
      className={`bg-surface flex h-full w-full flex-col gap-1.5 rounded-(--radius) p-3 text-start ${PRESS}`}
      // The selection ring is an inset shadow, so the outline stays free for the focus ring.
      style={{ boxShadow: selected ? `inset 0 0 0 2px ${color}` : undefined }}
    >
      <span className="flex min-w-0 items-center gap-2">
        <span
          aria-hidden
          className="relative flex size-6 shrink-0 items-center justify-center rounded-(--radius-inner)"
          style={{ color }}
        >
          <TintFill color={color} />
          <Icon className="relative size-3.5" aria-hidden />
        </span>
        <span id={labelId} className="t-caption text-secondary truncate">
          {MEASURE_LABELS[measure]}
        </span>
      </span>
      <span id={valueId} className="t-screen-title t-num">
        {text.total === null ? (
          NOT_RECORDED_VALUE
        ) : (
          <AnimatedNumber
            value={text.total}
            format={(total) => measureValue(measure, total)}
            drawIn={drawIn}
          />
        )}
      </span>
      <svg
        ref={sparkRef}
        aria-hidden
        viewBox={`0 0 ${SPARK_WIDTH} ${SPARK_HEIGHT}`}
        preserveAspectRatio="none"
        className="block h-9 w-full overflow-visible"
      >
        {/* Grows from the bottom edge as the tiles draw in. */}
        <g transform={`translate(0 ${SPARK_HEIGHT * (1 - drawIn)}) scale(1 ${drawIn})`}>
          <path d={area} fillOpacity={0.15} style={{ fill: color }} />
          <path
            d={line}
            fill="none"
            strokeWidth={2}
            strokeLinejoin="round"
            strokeLinecap="round"
            vectorEffect="non-scaling-stroke"
            style={{ stroke: color }}
          />
        </g>
      </svg>
      {text.note && (
        <span id={noteId} className="t-caption text-secondary t-num">
          {text.note}
        </span>
      )}
    </AriaToggleButton>
  )
}
