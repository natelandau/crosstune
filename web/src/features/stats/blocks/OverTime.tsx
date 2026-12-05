import { useState } from 'react'
// eslint-disable-next-line no-restricted-imports -- Chart blocks
import { ToggleButton as AriaToggleButton } from 'react-aria-components'
import {
  ALL_TIME,
  averageLine,
  MEASURE_LABELS,
  measureLine,
  measureUnitLine,
  measureValue,
  monthLabel,
  MONTHS_HEADER,
  NOT_RECORDED_VALUE,
  notRecordedBefore,
  overTimeChartLabel,
  periodScope,
  selectedBarLine,
  seriesScope,
} from '../copy'
import { MEASURE_ICONS, measureTotal, shownMeasures, STATS_COLOR_VALUES } from '../measures'
import type { Measure, PeriodStats, SeriesPoint, StatsOverview } from '../types'
import { PRESS } from '../../../ui/press'
import { StatsCard } from './StatsCard'
import { TintFill } from './TintFill'

/** The chart's drawing box; the SVG stretches it to the card's width. */
const SLOT_WIDTH = 10
const CHART_HEIGHT = 100
/** The share of a slot the period's bar fills, centered over the year before's wider bar. */
const BAR_SHARE = 0.6

/** A slot of the chart: the period's point, and the same month of the year before. */
interface Slot {
  point: SeriesPoint
  previous: SeriesPoint | undefined
}

function valueOf(point: SeriesPoint | undefined, measure: Measure): number {
  return point ? (measureTotal(point.values, measure) ?? 0) : 0
}

function seriesLabel(label: string): string {
  return label.length === 4 ? label : monthLabel(label)
}

/**
 * The Over time card: a picker of the shown measures, the period total in the measure's color,
 * and one bar per month (or per year in a long All time) with the same month of the year before
 * behind it and a dashed line at the average. Pressing or hovering a bar shows that point
 * against the year before; pressing the selected bar again clears it.
 */
export function OverTime({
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
  // Kept with its measure, so a measure picked from a tile or a chip starts with no selection.
  const [selection, setSelection] = useState<{ measure: Measure; label: string } | null>(null)
  const [hovered, setHovered] = useState<string | null>(null)
  const selected = selection?.measure === measure ? selection.label : null
  const color = STATS_COLOR_VALUES[measure]
  const slots: Slot[] = stats.series.map((point, index) => ({
    point,
    previous: stats.previous_series[index],
  }))
  const shown = slots.find((slot) => slot.point.label === (hovered ?? selected))
  const max = Math.max(
    1,
    ...slots.flatMap((slot) => [valueOf(slot.point, measure), valueOf(slot.previous, measure)]),
  )
  const average =
    slots.length === 0
      ? 0
      : slots.reduce((sum, slot) => sum + valueOf(slot.point, measure), 0) / slots.length
  const scope = periodScope(stats.period, overview.first_month, today)
  const total = measureTotal(stats.totals, measure)
  const hasPrevious = stats.previous_series.length > 0

  let headline: string
  let secondary: string
  if (shown) {
    const value = valueOf(shown.point, measure)
    headline = measureValue(measure, value)
    secondary = shown.previous
      ? selectedBarLine(
          measure,
          value,
          seriesScope(shown.point.label),
          valueOf(shown.previous, measure),
          seriesScope(shown.previous.label),
        )
      : measureUnitLine(measure, value, seriesScope(shown.point.label))
  } else if (total === null) {
    headline = NOT_RECORDED_VALUE
    secondary = overview.tracking_start ? notRecordedBefore(overview.tracking_start) : ''
  } else {
    headline = measureValue(measure, total)
    secondary = measureUnitLine(measure, total, scope)
  }

  const chartWidth = Math.max(1, slots.length) * SLOT_WIDTH
  const barHeight = (value: number) => (value / max) * CHART_HEIGHT
  const averageY = CHART_HEIGHT - barHeight(average)
  const first = slots[0]?.point.label
  const last = slots[slots.length - 1]?.point.label

  return (
    <StatsCard
      icon={MEASURE_ICONS[measure]}
      color={measure}
      title={MONTHS_HEADER}
      wide
      headline={headline}
      headlineInColor
      secondary={secondary}
      live
      controls={
        <div className="flex flex-wrap gap-1">
          {shownMeasures(overview.uses_learning).map((chip) => (
            <AriaToggleButton
              key={chip}
              isSelected={chip === measure}
              // The shown measure stays selected: pressing its chip again keeps it.
              onChange={() => onSelectMeasure(chip)}
              className={`t-caption hover:bg-tint-subtle relative inline-flex min-h-(--size-compact) items-center rounded-(--radius-capsule) px-3 outline-2 -outline-offset-2 ${PRESS}`}
              style={{ outlineColor: chip === measure ? STATS_COLOR_VALUES[chip] : 'transparent' }}
            >
              {chip === measure && <TintFill color={STATS_COLOR_VALUES[chip]} />}
              <span className="relative">{MEASURE_LABELS[chip]}</span>
            </AriaToggleButton>
          ))}
        </div>
      }
    >
      <div className="relative h-40" onPointerLeave={() => setHovered(null)}>
        <svg
          aria-hidden
          viewBox={`0 0 ${chartWidth} ${CHART_HEIGHT}`}
          preserveAspectRatio="none"
          className="border-default absolute inset-0 h-full w-full overflow-visible border-b"
        >
          {slots.map((slot, index) => {
            const x = index * SLOT_WIDTH
            const value = valueOf(slot.point, measure)
            const dimmed = shown !== undefined && shown !== slot
            return (
              <g key={slot.point.label}>
                {slot.previous && (
                  <rect
                    x={x + SLOT_WIDTH * 0.05}
                    width={SLOT_WIDTH * 0.9}
                    y={CHART_HEIGHT - barHeight(valueOf(slot.previous, measure))}
                    height={barHeight(valueOf(slot.previous, measure))}
                    className="fill-text-tertiary"
                    // Light enough that the period's bars lead; the legend names the year.
                    opacity={0.4}
                  />
                )}
                <rect
                  x={x + (SLOT_WIDTH * (1 - BAR_SHARE)) / 2}
                  width={SLOT_WIDTH * BAR_SHARE}
                  y={CHART_HEIGHT - barHeight(value)}
                  height={barHeight(value)}
                  style={{ fill: color }}
                  opacity={dimmed ? 0.35 : 1}
                />
              </g>
            )
          })}
          <line
            x1={0}
            x2={chartWidth}
            y1={averageY}
            y2={averageY}
            strokeWidth={1.5}
            strokeDasharray="4 3"
            vectorEffect="non-scaling-stroke"
            className="stroke-text-tertiary"
          />
        </svg>
        <div
          role="group"
          aria-label={overTimeChartLabel(measure, scope)}
          className="absolute inset-0 flex"
        >
          {slots.map((slot) => (
            <AriaToggleButton
              key={slot.point.label}
              isSelected={selected === slot.point.label}
              onChange={(isSelected) => {
                setSelection(isSelected ? { measure, label: slot.point.label } : null)
                setHovered(null)
              }}
              aria-label={measureLine(
                measure,
                valueOf(slot.point, measure),
                seriesScope(slot.point.label),
              )}
              onHoverStart={() => setHovered(slot.point.label)}
              className="h-full min-w-0 flex-1 cursor-default rounded-(--radius-item)"
            />
          ))}
        </div>
      </div>
      {first && last && (
        <div aria-hidden className="t-caption text-secondary t-num flex justify-between">
          <span>{seriesLabel(first)}</span>
          <span>{seriesLabel(last)}</span>
        </div>
      )}
      <ul className="t-caption text-secondary t-num flex flex-wrap items-center gap-x-4 gap-y-1">
        <li className="flex items-center gap-1.5">
          <span
            aria-hidden
            className="size-2.5 rounded-(--radius-item)"
            style={{ background: color }}
          />
          {stats.period.kind === 'all_time' ? ALL_TIME : stats.period.year}
        </li>
        {hasPrevious && stats.period.kind === 'year' && (
          <li className="flex items-center gap-1.5">
            <span
              aria-hidden
              className="bg-text-tertiary size-2.5 rounded-(--radius-item) opacity-40"
            />
            {stats.period.year - 1}
          </li>
        )}
        <li className="flex items-center gap-1.5">
          <span aria-hidden className="border-text-tertiary w-3.5 border-t-[1.5px] border-dashed" />
          {averageLine(measure, average)}
        </li>
      </ul>
    </StatsCard>
  )
}
