import { useRef, useState, type ReactNode } from 'react'
import { useMotionValueEvent } from 'motion/react'
// eslint-disable-next-line no-restricted-imports -- Chart blocks
import { ToggleButton as AriaToggleButton } from 'react-aria-components'
import {
  ALL_TIME,
  averageLine,
  MEASURE_LABELS,
  measureLine,
  measureUnitLine,
  measureValue,
  MONTHS_HEADER,
  NOT_RECORDED_VALUE,
  notRecordedBefore,
  overTimeChartLabel,
  periodScope,
  selectedBarLine,
  seriesPointLabel,
  seriesScope,
  untrackedBarLabel,
} from '../copy'
import {
  MEASURE_ICONS,
  measureTotal,
  shownMeasures,
  STATS_COLOR_VALUES,
  STATS_TINT_VALUES,
} from '../measures'
import { periodKey } from '../period'
import type { Measure, PeriodStats, SeriesPoint, StatsOverview } from '../types'
import { Capsule } from '../../../ui/Capsule'
import { useResetOnChange } from '../../../ui/useResetOnChange'
import { DRAW_TRANSITION_CSS, useDrawnValues, useFadeOnChange } from '../useDrawIn'
import { rowSteps, useGridCursor, useGridPointer } from '../../../ui/useGridCursor'
import { AnimatedNumber } from './AnimatedNumber'
import { StatsCard } from './StatsCard'

/** The chart's drawing box; the SVG stretches it to the card's width. */
const SLOT_WIDTH = 10
const CHART_HEIGHT = 100
/** The share of a slot the period's bar fills, centered over the year before's wider bar. */
const BAR_SHARE = 0.6
/** Every arrow moves one bar: left and up to the earlier, right and down to the later. */
const BAR_STEPS = rowSteps(1)

/** A slot of the chart: the period's point, and the same month of the year before. */
interface Slot {
  point: SeriesPoint
  previous: SeriesPoint | undefined
}

/** A point's value, or null for time playing before tracking started or a missing point. */
function valueOf(point: SeriesPoint | undefined, measure: Measure): number | null {
  return point ? measureTotal(point.values, measure) : null
}

interface Readout {
  headline: string
  secondary: string
}

/**
 * The Over time card: a picker of the shown measures, the period total in the measure's color,
 * and one bar per month (or per year in a long All time) with the same month of the year before
 * behind it and a dashed line at the average. Pressing or hovering a bar shows that point
 * against the year before; pressing the selected bar again clears it. The bars are one tab stop,
 * walked with the arrow keys. A new measure or period starts with no selection, while the bars
 * move to their new heights.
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
  const [selected, setSelected] = useState<string | null>(null)
  // A new measure, from a tile or a chip, or a new period starts with no selection.
  const measureAndPeriod = `${measure} ${periodKey(stats.period)}`
  useResetOnChange(measureAndPeriod, () => setSelected(null))
  const color = STATS_COLOR_VALUES[measure]
  const slots: Slot[] = stats.series.map((point, index) => ({
    point,
    previous: stats.previous_series[index],
  }))
  const barsRef = useRef<HTMLDivElement>(null)
  // The cursor is the bar that holds the tab stop; an arrow moves it, and the focus with it.
  const [cursorIndex, setCursorIndex] = useState(0)
  const tabStop = Math.min(cursorIndex, slots.length - 1)
  const cursor = useGridCursor(slots.length, {
    steps: BAR_STEPS,
    chosen: tabStop,
    onChoose: (index) => {
      setCursorIndex(index)
      barsRef.current?.querySelectorAll<HTMLElement>('[data-cell]')[index]?.focus()
    },
  })
  const grid = useGridPointer(
    cursor,
    (label) => label,
    (label) => slots.findIndex((slot) => slot.point.label === label),
  )
  const shown = slots.find((slot) => slot.point.label === (grid.hovered ?? selected))
  const pressed = slots.find((slot) => slot.point.label === selected)
  // Months before tracking have no value, so they stay out of the average.
  const known = slots.flatMap((slot) => valueOf(slot.point, measure) ?? [])
  const average =
    known.length === 0 ? null : known.reduce((sum, value) => sum + value, 0) / known.length
  const scope = periodScope(stats.period, overview.first_month, today)
  const total = measureTotal(stats.totals, measure)
  const hasPrevious = stats.previous_series.length > 0

  const untracked: Readout = {
    headline: NOT_RECORDED_VALUE,
    secondary: overview.tracking_start ? notRecordedBefore(overview.tracking_start) : '',
  }
  const pointReadout = (slot: Slot): Readout => {
    const value = valueOf(slot.point, measure)
    if (value === null) return untracked
    const previous = valueOf(slot.previous, measure)
    const pointScope = seriesScope(slot.point.label)
    return {
      headline: measureValue(measure, value),
      secondary:
        slot.previous && previous !== null
          ? selectedBarLine(measure, value, pointScope, previous, seriesScope(slot.previous.label))
          : measureUnitLine(measure, value, pointScope),
    }
  }
  const barLabel = (slot: Slot): string => {
    const value = valueOf(slot.point, measure)
    if (value === null && overview.tracking_start) {
      return untrackedBarLabel(slot.point.label, overview.tracking_start)
    }
    return measureLine(measure, value ?? 0, seriesScope(slot.point.label))
  }
  const readout: Readout = shown
    ? pointReadout(shown)
    : total === null
      ? untracked
      : {
          headline: measureValue(measure, total),
          secondary: measureUnitLine(measure, total, scope),
        }
  // The period total counts; a pointed-at bar's value shows at once.
  const headline: ReactNode =
    shown || total === null ? (
      readout.headline
    ) : (
      <AnimatedNumber
        // A new measure shows its total at once, never counting from another measure's total.
        key={measure}
        value={total}
        format={(value) => measureValue(measure, value)}
      />
    )
  const pressedReadout = pressed ? pointReadout(pressed) : undefined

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
      secondary={readout.secondary}
      announcement={pressedReadout ? `${pressedReadout.headline} ${pressedReadout.secondary}` : ''}
      controls={
        <div className="flex flex-wrap gap-1">
          {shownMeasures(overview.uses_learning).map((chip) => (
            <Capsule
              key={chip}
              label={MEASURE_LABELS[chip]}
              isSelected={chip === measure}
              // The shown measure stays selected: pressing its chip again keeps it.
              onChange={() => onSelectMeasure(chip)}
              chartColor={{ ring: STATS_COLOR_VALUES[chip], tint: STATS_TINT_VALUES[chip] }}
            />
          ))}
        </div>
      }
    >
      <div className="relative h-40">
        <Bars
          slots={slots}
          measure={measure}
          average={average}
          shown={shown}
          measureAndPeriod={measureAndPeriod}
        />
        <div
          ref={barsRef}
          role="group"
          aria-label={overTimeChartLabel(measure, scope)}
          className="absolute inset-0 flex"
          {...grid.gridProps}
        >
          {slots.map((slot, index) => (
            <AriaToggleButton
              key={slot.point.label}
              data-cell={slot.point.label}
              isSelected={selected === slot.point.label}
              excludeFromTabOrder={index !== tabStop}
              onChange={(isSelected) => {
                setSelected(isSelected ? slot.point.label : null)
                grid.choose(slot.point.label)
              }}
              aria-label={barLabel(slot)}
              className="h-full min-w-0 flex-1 cursor-default rounded-(--radius-item)"
            />
          ))}
        </div>
      </div>
      {first && last && (
        <div aria-hidden className="t-caption text-secondary t-num flex justify-between">
          <span>{seriesPointLabel(first)}</span>
          <span>{seriesPointLabel(last)}</span>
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
            <span aria-hidden className="bg-text-tertiary size-2.5 rounded-(--radius-item)" />
            {stats.period.year - 1}
          </li>
        )}
        {average !== null && (
          <li className="flex items-center gap-1.5">
            <span
              aria-hidden
              className="border-text-tertiary w-3.5 border-t-[1.5px] border-dashed"
            />
            {averageLine(measure, average)}
          </li>
        )}
      </ul>
    </StatsCard>
  )
}

/** Sets a bar's top and height, or the average line's height, to `height` above the baseline. */
function placeAt(element: SVGElement, height: number) {
  const top = String(CHART_HEIGHT - height)
  if (element.tagName === 'line') {
    element.setAttribute('y1', top)
    element.setAttribute('y2', top)
    return
  }
  element.setAttribute('y', top)
  element.setAttribute('height', String(height))
}

/**
 * The chart's bars and average line. They grow from the baseline as the card draws in, and move
 * to their new heights, and to a new measure's color, when the period or the measure changes.
 */
function Bars({
  slots,
  measure,
  average,
  shown,
  measureAndPeriod,
}: {
  slots: readonly Slot[]
  measure: Measure
  average: number | null
  shown: Slot | undefined
  /** Names the measure and the period, for the fade that stands in for the moves. */
  measureAndPeriod: string
}) {
  const svgRef = useRef<SVGSVGElement>(null)
  useFadeOnChange(svgRef, measureAndPeriod)
  const color = STATS_COLOR_VALUES[measure]
  const max = Math.max(
    1,
    ...slots.flatMap((slot) => [
      valueOf(slot.point, measure) ?? 0,
      valueOf(slot.previous, measure) ?? 0,
    ]),
  )
  const heightOf = (value: number | null) => ((value ?? 0) / max) * CHART_HEIGHT
  // Heights rather than values move, so a new measure's scale never jumps. The average leads and
  // each slot follows, so a period with more slots only adds to the end.
  const heights = useDrawnValues([
    heightOf(average),
    ...slots.flatMap((slot) => [
      heightOf(valueOf(slot.point, measure)),
      heightOf(valueOf(slot.previous, measure)),
    ]),
  ])
  // The bars move with no render per frame: each change writes their heights in place.
  useMotionValueEvent(heights, 'change', (latest) => {
    for (const element of svgRef.current?.querySelectorAll<SVGElement>('[data-height]') ?? []) {
      placeAt(element, latest[Number(element.dataset.height)] ?? 0)
    }
  })
  const [averageHeight = 0, ...slotHeights] = heights.get()
  const chartWidth = Math.max(1, slots.length) * SLOT_WIDTH
  return (
    <svg
      ref={svgRef}
      aria-hidden
      viewBox={`0 0 ${chartWidth} ${CHART_HEIGHT}`}
      preserveAspectRatio="none"
      className="border-default absolute inset-0 h-full w-full overflow-visible border-b"
    >
      {slots.map((slot, index) => {
        const x = index * SLOT_WIDTH
        const height = slotHeights[index * 2] ?? 0
        const previousHeight = slotHeights[index * 2 + 1] ?? 0
        const dimmed = shown !== undefined && shown !== slot
        return (
          <g key={slot.point.label}>
            {valueOf(slot.previous, measure) !== null && (
              <rect
                data-height={index * 2 + 2}
                x={x + SLOT_WIDTH * 0.05}
                width={SLOT_WIDTH * 0.9}
                y={CHART_HEIGHT - previousHeight}
                height={previousHeight}
                // Full strength: any lighter, it falls under 3:1 on the surface.
                className="fill-text-tertiary"
              />
            )}
            {valueOf(slot.point, measure) !== null && (
              <rect
                data-height={index * 2 + 1}
                x={x + (SLOT_WIDTH * (1 - BAR_SHARE)) / 2}
                width={SLOT_WIDTH * BAR_SHARE}
                y={CHART_HEIGHT - height}
                height={height}
                style={{
                  fill: color,
                  opacity: dimmed ? 'var(--stats-bar-dimmed-opacity)' : undefined,
                  transition: `fill ${DRAW_TRANSITION_CSS}`,
                }}
              />
            )}
          </g>
        )
      })}
      {average !== null && (
        <line
          data-height={0}
          x1={0}
          x2={chartWidth}
          y1={CHART_HEIGHT - averageHeight}
          y2={CHART_HEIGHT - averageHeight}
          strokeWidth={1.5}
          strokeDasharray="4 3"
          vectorEffect="non-scaling-stroke"
          className="stroke-text-tertiary"
        />
      )}
    </svg>
  )
}
