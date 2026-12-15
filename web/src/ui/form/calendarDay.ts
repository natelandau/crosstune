/**
 * A day on the calendar with no time or time zone; `month` runs 1 to 12. A plain record, so code
 * outside the lazily loaded date controls never loads a date library.
 */
export interface CalendarDay {
  year: number
  month: number
  day: number
}

/** Years before this one are not stored dates. */
export const EARLIEST_YEAR = 1000

/**
 * The calendar day it is now in `timeZone`, for the latest day a date field accepts. A day is
 * local: UTC can already be tomorrow where the person is.
 */
export function todayIn(timeZone: string): CalendarDay {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone,
    calendar: 'gregory',
    numberingSystem: 'latn',
    year: 'numeric',
    month: 'numeric',
    day: 'numeric',
  }).formatToParts(new Date())
  const part = (type: 'year' | 'month' | 'day') =>
    Number(parts.find((each) => each.type === type)?.value)
  return { year: part('year'), month: part('month'), day: part('day') }
}

/** The calendar day it is now where the device is. */
export const deviceToday = (): CalendarDay =>
  todayIn(Intl.DateTimeFormat().resolvedOptions().timeZone)

const STORED_DAY = /^(\d{4})-(\d{2})-(\d{2})$/

/** A day stored as `YYYY-MM-DD`, or null for an empty or unreadable one. */
export function storedDay(text: string | null | undefined): CalendarDay | null {
  const match = text ? STORED_DAY.exec(text) : null
  if (!match) return null
  const [, year, month, day] = match.map(Number) as [number, number, number, number]
  const date = new Date(0)
  // setUTCFullYear, unlike Date.UTC, never reads a year below 100 as 19xx.
  date.setUTCFullYear(year, month - 1, day)
  // Date moves an impossible day, such as February 30, to the next real one.
  return date.getUTCMonth() === month - 1 && date.getUTCDate() === day ? { year, month, day } : null
}

/** A day as it is stored: `YYYY-MM-DD`. */
export const storedText = ({ year, month, day }: CalendarDay): string =>
  [
    String(year).padStart(4, '0'),
    String(month).padStart(2, '0'),
    String(day).padStart(2, '0'),
  ].join('-')
