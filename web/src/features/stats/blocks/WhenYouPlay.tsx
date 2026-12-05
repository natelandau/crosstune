import { Clock } from 'lucide-react'
import { memo, useMemo, useState } from 'react'
import {
  busiestTimeHeadline,
  hourCellDetail,
  hourLabel,
  WHEN_YOU_PLAY_HEADER,
  weekdayShortName,
} from '../copy'
import type { BusiestTime, Level } from '../types'
import { rowSteps, useGridCursor, useGridPointer } from '../../../ui/useGridCursor'
import { HEAT_FILLS, heatEdge } from './heat'
import { StatsCard } from './StatsCard'

const HOURS = 24
/** The hours labeled under the grid: its two ends, and every six hours between. */
const LABELED_HOURS = [0, 6, 12, 18, 23]

/** A cell's step of the ramp, by its share of the busiest cell. */
function levelOf(ms: number, max: number): Level {
  if (ms <= 0 || max <= 0) return 0
  const share = ms / max
  if (share <= 0.25) return 1
  if (share <= 0.5) return 2
  if (share <= 0.75) return 3
  return 4
}

/**
 * The When you play card: a row per weekday, Monday first, of 24 hours, shaded in the heatmap
 * ramp by the time playing recordings and the recordings made in each. The headline names the
 * busiest weekday and part of the day. The grid is one tab stop; a press, a hover, or the arrow
 * keys show a cell's weekday, hour, and time under the headline.
 */
export function WhenYouPlay({ hours, busiest }: { hours: number[][]; busiest: BusiestTime }) {
  const { cells, max, labels } = useMemo(() => {
    const flat = hours.flat()
    return {
      cells: flat,
      max: Math.max(0, ...flat),
      labels: flat.map((ms, index) => hourCellDetail(Math.floor(index / HOURS), index % HOURS, ms)),
    }
  }, [hours])
  const [selected, setSelected] = useState<number | null>(null)
  const cursor = useGridCursor(cells.length, {
    steps: rowSteps(HOURS),
    // The first arrow lands on the busiest hour, the cell the headline names.
    first: cells.indexOf(max),
    chosen: selected,
    onChoose: setSelected,
  })
  const { hovered, gridProps } = useGridPointer(cursor, Number, (index) => index)
  const shown = hovered ?? selected

  return (
    <StatsCard
      icon={Clock}
      color="time_playing"
      title={WHEN_YOU_PLAY_HEADER}
      headline={busiestTimeHeadline(busiest)}
      secondary={<span className="block min-h-lh">{shown === null ? '' : labels[shown]}</span>}
      announcement={selected === null ? '' : labels[selected]}
    >
      <div
        role="group"
        aria-label={WHEN_YOU_PLAY_HEADER}
        tabIndex={0}
        className="flex flex-col gap-0.5 rounded-(--radius-item)"
        {...gridProps}
      >
        <HourGrid hours={hours} max={max} labels={labels} selected={selected} />
      </div>
    </StatsCard>
  )
}

/**
 * The weekday rows of hour cells and the hour labels, apart from the card, so a hover redraws
 * only the line under the headline and never the grid.
 */
const HourGrid = memo(function HourGrid({
  hours,
  max,
  labels,
  selected,
}: {
  hours: number[][]
  max: number
  /** Each cell's detail, in reading order. */
  labels: readonly string[]
  selected: number | null
}) {
  return (
    <>
      {hours.map((row, weekday) => (
        <div key={weekday} className="flex items-center gap-0.5">
          <span aria-hidden className="t-caption text-secondary w-8 shrink-0">
            {weekdayShortName(weekday)}
          </span>
          {row.map((ms, hour) => {
            const index = weekday * HOURS + hour
            const level = levelOf(ms, max)
            return (
              <div
                key={hour}
                data-cell={index}
                role={ms > 0 ? 'img' : undefined}
                aria-label={ms > 0 ? labels[index] : undefined}
                aria-hidden={ms > 0 ? undefined : true}
                className={`aspect-square min-w-0 flex-1 rounded-[2px] ${HEAT_FILLS[level]} ${heatEdge(level, index === selected)}`}
              />
            )
          })}
        </div>
      ))}
      <div aria-hidden className="t-caption text-secondary t-num flex justify-between pl-8.5">
        {LABELED_HOURS.map((hour) => (
          <span key={hour}>{hourLabel(hour)}</span>
        ))}
      </div>
    </>
  )
})
