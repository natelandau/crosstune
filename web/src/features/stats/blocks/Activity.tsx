import { CalendarDays } from 'lucide-react'
import { memo, useId, useMemo, type ReactNode } from 'react'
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
import { emptyActivityDay } from '../periodStats'
import type { Activity as ActivityData, ActivityDay, Level } from '../types'
import {
  useGridCursor,
  useGridPointer,
  WEEK_COLUMN_STEPS,
  WEEK_ROW_STEPS,
} from '../../../ui/useGridCursor'
import { StatsCard } from './StatsCard'
import { HEAT_FILLS, heatEdge } from './heat'

/** One day of the calendar span, with its activity, or none for a day with no music. */
interface CalendarDay {
  date: string
  day: ActivityDay | undefined
  /** After the period's last day, such as the rest of the current year: shown, never chosen. */
  after: boolean
  /** What the day's cell is called for assistive technology, for a day with activity. */
  label: string
}

function cellClass(level: Level, selected: boolean, after: boolean): string {
  return `aspect-square rounded-[2px] ${HEAT_FILLS[level]} ${heatEdge(level, selected)} ${after ? 'opacity-40' : ''}`
}

/** The calendar's span: its 12 months, every day in them, and those days by month. */
interface CalendarSpan {
  months: readonly string[]
  days: readonly CalendarDay[]
  daysByMonth: ReadonlyMap<string, readonly CalendarDay[]>
  byDate: ReadonlyMap<string, ActivityDay>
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
  const { start, end } = activity

  const span = useMemo((): CalendarSpan => {
    const byDate = new Map(activity.days.map((day) => [day.date, day]))
    const first = start.slice(0, 7)
    const months = monthsBetween(first, addMonths(first, 11))
    const last = monthEnd(months[months.length - 1]!)
    const days: CalendarDay[] = []
    const daysByMonth = new Map<string, CalendarDay[]>(months.map((month) => [month, []]))
    for (let date = `${first}-01`; date <= last; date = addDays(date, 1)) {
      const day = byDate.get(date)
      const entry = {
        date,
        day,
        after: date > end,
        label: day ? activityDayDetail(day, today) : '',
      }
      days.push(entry)
      daysByMonth.get(date.slice(0, 7))?.push(entry)
    }
    return { months, days, daysByMonth, byDate }
  }, [activity.days, start, end, today])

  // The cursor walks the period's days, start through end, apart from the calendar's span.
  const dayCount = daysSinceEpoch(end) - daysSinceEpoch(start) + 1
  const indexOf = (date: string) => daysSinceEpoch(date) - daysSinceEpoch(start)
  const selectedIndex = selectedDate === null ? null : indexOf(selectedDate)
  const cursor = useGridCursor(dayCount, {
    steps: calendars ? WEEK_ROW_STEPS : WEEK_COLUMN_STEPS,
    chosen:
      selectedIndex !== null && selectedIndex >= 0 && selectedIndex < dayCount
        ? selectedIndex
        : null,
    onChoose: (index) => onSelectDate(addDays(start, index)),
  })

  const detailOf = (date: string) =>
    activityDayDetail(span.byDate.get(date) ?? emptyActivityDay(date), today)
  // A day after the period's last answers neither a press nor a hover.
  const { hovered, gridProps } = useGridPointer(
    cursor,
    (date) => (date <= end ? date : null),
    indexOf,
  )
  const shown = hovered ?? selectedDate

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
        {...gridProps}
      >
        <ActivityGrid span={span} calendars={calendars} selectedDate={selectedDate} />
      </div>
    </StatsCard>
  )
}

function Cell({ entry, selected }: { entry: CalendarDay; selected: boolean }) {
  return (
    <div
      data-cell={entry.date}
      role={entry.day ? 'img' : undefined}
      aria-label={entry.day ? entry.label : undefined}
      aria-hidden={entry.day ? undefined : true}
      className={cellClass(entry.day?.level ?? 0, selected, entry.after)}
    />
  )
}

function blanks(count: number, key: string): ReactNode[] {
  return Array.from({ length: count }, (_, index) => <div key={`${key}-${index}`} aria-hidden />)
}

/**
 * The calendar's cells, apart from the card, so a hover redraws only the line under the
 * headline and never the year of cells.
 */
const ActivityGrid = memo(function ActivityGrid({
  span,
  calendars,
  selectedDate,
}: {
  span: CalendarSpan
  calendars: boolean
  selectedDate: string | null
}) {
  const idPrefix = useId()
  const cell = (entry: CalendarDay) => (
    <Cell key={entry.date} entry={entry} selected={entry.date === selectedDate} />
  )
  if (!calendars) return <YearGrid days={span.days} cell={cell} />
  return (
    <div className="grid grid-cols-3 gap-x-3 gap-y-3.5">
      {span.months.map((month) => {
        const labelId = `${idPrefix}-${month}`
        return (
          <div key={month} role="group" aria-labelledby={labelId}>
            <span id={labelId} className="t-caption text-secondary block pb-1">
              {monthLabel(month)}
            </span>
            <div className="grid grid-cols-7 gap-0.5">
              {blanks(weekday(`${month}-01`), month)}
              {span.daysByMonth.get(month)?.map(cell)}
            </div>
          </div>
        )
      })}
    </div>
  )
})

/** A column per week from Sunday, with the short month over the week that holds its 1st. */
function YearGrid({
  days,
  cell,
}: {
  days: readonly CalendarDay[]
  cell: (entry: CalendarDay) => ReactNode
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
