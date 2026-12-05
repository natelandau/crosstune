import { isLeapYear, monthEnd, monthsBetween, yearLabel, yearOf } from './calendar'
import type { Period, StatsOverview } from './types'

/** Local dates, `YYYY-MM-DD`, both ends included. */
export interface DateRange {
  start: string
  end: string
}

/** Whether `date`, `YYYY-MM-DD`, falls in `range`, both ends included. */
export function rangeContains(range: DateRange, date: string): boolean {
  return date >= range.start && date <= range.end
}

/** One text per period, to key what is shown or stored for that period. */
export function periodKey(period: Period): string {
  return period.kind === 'all_time' ? period.kind : String(period.year)
}

export interface SeriesSpan extends DateRange {
  /** `YYYY-MM` for a month, `YYYY` for a year. */
  label: string
}

// All time draws one point per month up to this many months, else one per year.
const MAX_MONTHLY_POINTS = 36

/** The same month and day in `year`; February 29 becomes February 28 in a year without it. */
function sameDateInYear(date: string, year: number): string {
  const monthDay = date.slice(5)
  return `${yearLabel(year)}-${monthDay === '02-29' && !isLeapYear(year) ? '02-28' : monthDay}`
}

/** The dates a period covers: a current year ends today, and All time starts at the oldest item. */
export function periodRange(period: Period, overview: StatsOverview, today: string): DateRange {
  if (period.kind === 'all_time') {
    return { start: overview.first_month ? `${overview.first_month}-01` : today, end: today }
  }
  const year = yearLabel(period.year)
  return {
    start: `${year}-01-01`,
    end: period.year === yearOf(today) ? today : `${year}-12-31`,
  }
}

/**
 * The span of the year before `year` that a year compares with: the whole year, or for the
 * current year January 1 to today's month and day, so a partial year never meets a full one.
 */
export function previousSpan(year: number, today: string): DateRange {
  const previous = year - 1
  return {
    start: `${yearLabel(previous)}-01-01`,
    end: year === yearOf(today) ? sameDateInYear(today, previous) : `${yearLabel(previous)}-12-31`,
  }
}

/** Every month of `year`, whole. */
export function yearMonthSpans(year: number): SeriesSpan[] {
  const label = yearLabel(year)
  return monthsBetween(`${label}-01`, `${label}-12`).map((month) => ({
    label: month,
    start: `${month}-01`,
    end: monthEnd(month),
  }))
}

/**
 * The points of a period's series, each cut to the period's range. A year has one per month
 * through its last month; All time has one per month up to 36 months, else one per year.
 */
export function seriesSpans(period: Period, range: DateRange): SeriesSpan[] {
  const firstMonth = range.start.slice(0, 7)
  const lastMonth = range.end.slice(0, 7)
  const months = monthsBetween(firstMonth, lastMonth)
  const clamp = (span: SeriesSpan): SeriesSpan => ({
    label: span.label,
    start: span.start < range.start ? range.start : span.start,
    end: span.end > range.end ? range.end : span.end,
  })
  if (period.kind === 'year' || months.length <= MAX_MONTHLY_POINTS) {
    return months.map((month) =>
      clamp({ label: month, start: `${month}-01`, end: monthEnd(month) }),
    )
  }
  const spans: SeriesSpan[] = []
  for (let year = yearOf(range.start); year <= yearOf(range.end); year++) {
    const label = yearLabel(year)
    spans.push(clamp({ label, start: `${label}-01-01`, end: `${label}-12-31` }))
  }
  return spans
}
