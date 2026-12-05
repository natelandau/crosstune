// Dates are `YYYY-MM-DD` strings and calendar arithmetic runs on UTC midnights, so a day
// is always one day long whatever the musician's zone does around a clock change.

const DAY_MS = 86_400_000

const formatters = new Map<string, Intl.DateTimeFormat>()
const dateTimeFormatters = new Map<string, Intl.DateTimeFormat>()

type DateParts = Partial<Record<Intl.DateTimeFormatPartTypes, string>>

function formatParts(format: Intl.DateTimeFormat, instant: string): DateParts {
  const parts: DateParts = {}
  for (const part of format.formatToParts(new Date(instant))) parts[part.type] = part.value
  return parts
}

function datePart(parts: DateParts): string {
  return `${parts.year!.padStart(4, '0')}-${parts.month}-${parts.day}`
}

/** The local `YYYY-MM-DD` of an instant in an IANA zone. */
export function localDate(instant: string, timeZone: string): string {
  let format = formatters.get(timeZone)
  if (!format) {
    format = new Intl.DateTimeFormat('en-US', {
      timeZone,
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
    })
    formatters.set(timeZone, format)
  }
  return datePart(formatParts(format, instant))
}

export interface LocalDateTime {
  /** `YYYY-MM-DD`. */
  date: string
  /** 0 for Monday through 6 for Sunday. */
  weekday: number
  hour: number
  minute: number
  second: number
  millisecond: number
}

/** The local wall-clock reading of an instant in an IANA zone, to place it in a day and hour. */
export function localDateTime(instant: string, timeZone: string): LocalDateTime {
  let format = dateTimeFormatters.get(timeZone)
  if (!format) {
    format = new Intl.DateTimeFormat('en-US', {
      timeZone,
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
      second: '2-digit',
      hourCycle: 'h23',
    })
    dateTimeFormatters.set(timeZone, format)
  }
  const parts = formatParts(format, instant)
  const date = datePart(parts)
  const ms = Date.parse(instant)
  return {
    date,
    weekday: (weekday(date) + 6) % 7,
    hour: Number(parts.hour),
    minute: Number(parts.minute),
    second: Number(parts.second),
    // Modern zone offsets are whole seconds, so the UTC milliseconds are the local ones.
    millisecond: ((ms % 1000) + 1000) % 1000,
  }
}

function toUtc(date: string): number {
  return Date.UTC(yearOf(date), Number(date.slice(5, 7)) - 1, Number(date.slice(8, 10)))
}

/**
 * How far the zone's wall clock runs ahead of UTC at the instant `instantMs` read as `local`,
 * to tell whether a stretch of time crosses a clock change.
 */
export function utcOffsetMs(local: LocalDateTime, instantMs: number): number {
  const wallClockMs =
    toUtc(local.date) +
    local.hour * 3_600_000 +
    local.minute * 60_000 +
    local.second * 1000 +
    local.millisecond
  return wallClockMs - instantMs
}

function fromUtc(ms: number): string {
  return new Date(ms).toISOString().slice(0, 10)
}

export function daysSinceEpoch(date: string): number {
  return Math.round(toUtc(date) / DAY_MS)
}

export function addDays(date: string, days: number): string {
  return fromUtc(toUtc(date) + days * DAY_MS)
}

/** 0 for Sunday through 6 for Saturday. */
export function weekday(date: string): number {
  return new Date(toUtc(date)).getUTCDay()
}

/** The year a `YYYY-MM-DD` or `YYYY-MM` text starts with. */
export function yearOf(date: string): number {
  return Number(date.slice(0, 4))
}

/** A year as the four digits a `YYYY-MM-DD` date starts with. */
export function yearLabel(year: number): string {
  return String(year).padStart(4, '0')
}

export function isLeapYear(year: number): boolean {
  return (year % 4 === 0 && year % 100 !== 0) || year % 400 === 0
}

/** The `YYYY-MM` that is `count` months after `month`; negative counts go back. */
export function addMonths(month: string, count: number): string {
  const index = yearOf(month) * 12 + Number(month.slice(5, 7)) - 1 + count
  const year = Math.floor(index / 12)
  return `${String(year).padStart(4, '0')}-${String((index % 12) + 1).padStart(2, '0')}`
}

/** Every `YYYY-MM` from `first` through `last`, inclusive. */
export function monthsBetween(first: string, last: string): string[] {
  const months: string[] = []
  for (let month = first; month <= last; month = addMonths(month, 1)) months.push(month)
  return months
}

/** The last `YYYY-MM-DD` of a `YYYY-MM`. */
export function monthEnd(month: string): string {
  return addDays(`${addMonths(month, 1)}-01`, -1)
}
