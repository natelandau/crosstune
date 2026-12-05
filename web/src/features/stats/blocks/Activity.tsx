import { CalendarDays } from 'lucide-react'
import {
  useId,
  useMemo,
  useState,
  type KeyboardEvent,
  type PointerEvent,
  type ReactNode,
  type SyntheticEvent,
} from 'react'
import { useFrame } from '../../../platform/frame'
import { addDays, addMonths, daysSinceEpoch, monthEnd, monthsBetween, weekday } from '../calendar'
import {
  ACTIVITY_HEADER,
  activityDayDetail,
  daysWithMusic,
  LAST_12_MONTHS,
  monthLabel,
  weekMonthLabels,
} from '../copy'
import type { Activity as ActivityData, ActivityDay, Level } from '../types'
import { useHeatmapCursor, WEEK_COLUMN_STEPS, WEEK_ROW_STEPS } from '../useHeatmapCursor'
import { StatsCard } from './StatsCard'
import { HEAT_FILLS } from './heat'

/** One day of the calendar span, with its activity, or none for a day with no music. */
interface CalendarDay {
  date: string
  day: ActivityDay | undefined
  /** After the period's last day, such as the rest of the current year: shown, never chosen. */
  after: boolean
  /** What the day's cell is called for assistive technology, for a day with activity. */
  label: string
}

function emptyDay(date: string): ActivityDay {
  return {
    date,
    playing_ms: 0,
    recordings: 0,
    tunes_added: 0,
    status_changes: 0,
    scan_views: 0,
    weight_ms: 0,
    level: 0,
  }
}

function cellClass(level: Level, selected: boolean, after: boolean): string {
  // The selection ring is a shadow, so the outline stays free for the focus ring.
  const edge = selected
    ? 'relative shadow-[0_0_0_2px_var(--text-primary)]'
    : level === 0
      ? 'shadow-[inset_0_0_0_1px_var(--border)]'
      : ''
  return `aspect-square rounded-[2px] ${HEAT_FILLS[level]} ${edge} ${after ? 'opacity-40' : ''}`
}

/**
 * The Activity card: the period's days with music, shaded by weight in the heatmap ramp, as 12
 * month calendars on a phone and one year grid on wider frames. In All time it covers the last
 * 12 months. The cells are too small to be targets, so the calendar is one tab stop that takes a
 * press, a hover, or the arrow keys, and shows the day's date and parts under the headline.
 */
export function Activity({
  activity,
  allTime,
  today,
  selectedDate,
  onSelectDate,
}: {
  activity: ActivityData
  allTime: boolean
  today: string
  selectedDate: string | null
  onSelectDate: (date: string) => void
}) {
  const calendars = useFrame() === 'phone'
  const [hovered, setHovered] = useState<string | null>(null)
  const idPrefix = useId()
  const { start, end } = activity

  const span = useMemo(() => {
    const byDate = new Map(activity.days.map((day) => [day.date, day]))
    const first = start.slice(0, 7)
    const months = monthsBetween(first, addMonths(first, 11))
    const last = monthEnd(months[months.length - 1]!)
    const days: CalendarDay[] = []
    for (let date = `${first}-01`; date <= last; date = addDays(date, 1)) {
      const day = byDate.get(date)
      days.push({
        date,
        day,
        after: date > end,
        label: day ? activityDayDetail(day, today) : '',
      })
    }
    return { months, days, byDate }
  }, [activity.days, start, end, today])

  // The cursor walks the period's days; the span's first day is the period's first.
  const dayCount = daysSinceEpoch(end) - daysSinceEpoch(span.days[0]!.date) + 1
  const indexOf = (date: string) => daysSinceEpoch(date) - daysSinceEpoch(span.days[0]!.date)
  const selectedIndex = selectedDate === null ? null : indexOf(selectedDate)
  const cursor = useHeatmapCursor(dayCount, {
    steps: calendars ? WEEK_ROW_STEPS : WEEK_COLUMN_STEPS,
    chosen:
      selectedIndex !== null && selectedIndex >= 0 && selectedIndex < dayCount
        ? selectedIndex
        : null,
    onChoose: (index) => onSelectDate(span.days[index]!.date),
  })

  const detailOf = (date: string) =>
    activityDayDetail(span.byDate.get(date) ?? emptyDay(date), today)
  const shown = hovered ?? selectedDate
  const dateAt = (event: SyntheticEvent) => {
    const date = (event.target as HTMLElement).closest<HTMLElement>('[data-date]')?.dataset.date
    return date && date <= end ? date : null
  }
  const press = (event: SyntheticEvent) => {
    const date = dateAt(event)
    if (date) cursor.choose(indexOf(date))
  }
  const point = (event: PointerEvent) => {
    // A scroll moves the cells under a still pointer and the browser reports a move with no
    // distance; that is not the musician pointing at a day.
    if (event.movementX !== 0 || event.movementY !== 0) setHovered(dateAt(event))
  }
  const move = (event: KeyboardEvent) => {
    if (cursor.move(event.key)) {
      event.preventDefault()
      setHovered(null)
    }
  }
  const cell = (entry: CalendarDay) => (
    <div
      key={entry.date}
      data-date={entry.date}
      role={entry.day ? 'img' : undefined}
      aria-label={entry.day ? entry.label : undefined}
      aria-hidden={entry.day ? undefined : true}
      className={cellClass(entry.day?.level ?? 0, entry.date === selectedDate, entry.after)}
    />
  )
  const blanks = (count: number, key: string) =>
    Array.from({ length: count }, (_, index) => <div key={`${key}-${index}`} aria-hidden />)

  return (
    <StatsCard
      icon={CalendarDays}
      color="time_playing"
      title={ACTIVITY_HEADER}
      wide
      headline={daysWithMusic(activity.active_days)}
      secondary={
        <span className="block min-h-lh">
          {shown ? detailOf(shown) : allTime ? LAST_12_MONTHS : ''}
        </span>
      }
      announcement={selectedDate ? detailOf(selectedDate) : ''}
    >
      <div
        role="group"
        aria-label={ACTIVITY_HEADER}
        tabIndex={0}
        className="rounded-(--radius-item)"
        onClick={press}
        onPointerMove={point}
        onPointerLeave={() => setHovered(null)}
        onKeyDown={move}
      >
        {calendars ? (
          <div className="grid grid-cols-3 gap-x-3 gap-y-3.5">
            {span.months.map((month) => {
              const days = span.days.filter((entry) => entry.date.startsWith(month))
              const labelId = `${idPrefix}-${month}`
              return (
                <div key={month} role="group" aria-labelledby={labelId}>
                  <span id={labelId} className="t-caption text-secondary block pb-1">
                    {monthLabel(month)}
                  </span>
                  <div className="grid grid-cols-7 gap-0.5">
                    {blanks(weekday(`${month}-01`), month)}
                    {days.map(cell)}
                  </div>
                </div>
              )
            })}
          </div>
        ) : (
          <YearGrid days={span.days} cell={cell} blanks={blanks} />
        )}
      </div>
    </StatsCard>
  )
}

/** A column per week from Sunday, with the short month over the week that holds its 1st. */
function YearGrid({
  days,
  cell,
  blanks,
}: {
  days: readonly CalendarDay[]
  cell: (entry: CalendarDay) => ReactNode
  blanks: (count: number, key: string) => ReactNode[]
}) {
  const lead = weekday(days[0]!.date)
  const columns = [...Array.from({ length: lead }, () => ({ date: '' })), ...days]
  return (
    <>
      <div
        aria-hidden
        className="t-caption text-secondary grid auto-cols-fr grid-flow-col gap-px pb-1 whitespace-nowrap"
      >
        {weekMonthLabels(columns).map((label, column) => (
          <span key={column} className="min-w-0 overflow-visible">
            {label}
          </span>
        ))}
      </div>
      <div className="grid auto-cols-fr grid-flow-col grid-rows-7 gap-px">
        {blanks(lead, 'lead')}
        {days.map(cell)}
      </div>
    </>
  )
}
