import { Clock } from 'lucide-react'
import { useState, type KeyboardEvent, type PointerEvent, type SyntheticEvent } from 'react'
import {
  busiestTimeHeadline,
  hourCellDetail,
  hourLabel,
  WHEN_YOU_PLAY_HEADER,
  weekdayInitial,
} from '../copy'
import type { BusiestTime, Level } from '../types'
import { rowSteps, useHeatmapCursor } from '../useHeatmapCursor'
import { HEAT_FILLS } from './heat'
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
  const cells = hours.flat()
  const max = Math.max(0, ...cells)
  const [hovered, setHovered] = useState<number | null>(null)
  const [selected, setSelected] = useState<number | null>(null)
  const cursor = useHeatmapCursor(cells.length, {
    steps: rowSteps(HOURS),
    // The first arrow lands on the busiest hour, the cell the headline names.
    first: cells.indexOf(max),
    chosen: selected,
    onChoose: setSelected,
  })
  const detailOf = (index: number) =>
    hourCellDetail(Math.floor(index / HOURS), index % HOURS, cells[index] ?? 0)
  const shown = hovered ?? selected

  const cellAt = (event: SyntheticEvent) => {
    const cell = (event.target as HTMLElement).closest<HTMLElement>('[data-cell]')?.dataset.cell
    return cell === undefined ? null : Number(cell)
  }
  const press = (event: SyntheticEvent) => {
    const index = cellAt(event)
    if (index !== null) cursor.choose(index)
  }
  const point = (event: PointerEvent) => {
    // A scroll reports a move with no distance under a still pointer; that is not pointing.
    if (event.movementX !== 0 || event.movementY !== 0) setHovered(cellAt(event))
  }
  const move = (event: KeyboardEvent) => {
    if (cursor.move(event.key)) {
      event.preventDefault()
      setHovered(null)
    }
  }

  return (
    <StatsCard
      icon={Clock}
      color="time_playing"
      title={WHEN_YOU_PLAY_HEADER}
      headline={busiestTimeHeadline(busiest)}
      secondary={<span className="block min-h-lh">{shown === null ? '' : detailOf(shown)}</span>}
      announcement={selected === null ? '' : detailOf(selected)}
    >
      <div
        role="group"
        aria-label={WHEN_YOU_PLAY_HEADER}
        tabIndex={0}
        className="flex flex-col gap-0.5 rounded-(--radius-item)"
        onClick={press}
        onPointerMove={point}
        onPointerLeave={() => setHovered(null)}
        onKeyDown={move}
      >
        {hours.map((row, weekday) => (
          <div key={weekday} className="flex items-center gap-0.5">
            <span aria-hidden className="t-caption text-secondary w-4 shrink-0">
              {weekdayInitial(weekday)}
            </span>
            {row.map((ms, hour) => {
              const index = weekday * HOURS + hour
              const level = levelOf(ms, max)
              const edge =
                index === selected
                  ? 'relative shadow-[0_0_0_2px_var(--text-primary)]'
                  : level === 0
                    ? 'shadow-[inset_0_0_0_1px_var(--border)]'
                    : ''
              return (
                <div
                  key={hour}
                  data-cell={index}
                  role={ms > 0 ? 'img' : undefined}
                  aria-label={ms > 0 ? detailOf(index) : undefined}
                  aria-hidden={ms > 0 ? undefined : true}
                  className={`aspect-square min-w-0 flex-1 rounded-[2px] ${HEAT_FILLS[level]} ${edge}`}
                />
              )
            })}
          </div>
        ))}
        <div aria-hidden className="t-caption text-secondary t-num flex justify-between pl-4.5">
          {LABELED_HOURS.map((hour) => (
            <span key={hour}>{hourLabel(hour)}</span>
          ))}
        </div>
      </div>
    </StatsCard>
  )
}
