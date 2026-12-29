import { lowerAscii } from '../list/characters'

/** Which of the two numbers in a date such as `5/1/2019` is the day. */
export type DateOrder = 'day_first' | 'month_first'

const FIRST_YEAR = 1900
const LAST_YEAR = 2099
const DAY_MS = 86_400_000

// Excel counts a day in 1900 that did not exist, so counting from here is right after it.
const DAY_ZERO_1900 = Date.UTC(1899, 11, 30)
const DAY_ZERO_1904 = Date.UTC(1904, 0, 1)

const MONTHS = [
  'january',
  'february',
  'march',
  'april',
  'may',
  'june',
  'july',
  'august',
  'september',
  'october',
  'november',
  'december',
]

const MONTH_NUMBERS: ReadonlyMap<string, number> = new Map([
  ...MONTHS.flatMap((name, index) =>
    [name, name.slice(0, 3), `${name.slice(0, 3)}.`].map(
      (spelling) => [spelling, index + 1] as const,
    ),
  ),
  ['sept', 9],
])

const YEAR_FIRST = /^(\d{4})([-/.])(\d{1,2})\2(\d{1,2})$/
const TWO_NUMBERS_AND_YEAR = /^(\d{1,2})([-/.])(\d{1,2})\2(\d{4})$/
const DAY_MONTH_YEAR = /^(\d{1,2})(?:\s+([A-Za-z]+\.?)\s+|-([A-Za-z]+\.?)-)(\d{4})$/
const MONTH_DAY_YEAR = /^([A-Za-z]+\.?)\s+(\d{1,2})(?:\s+|\s*,\s*)(\d{4})$/
const DAY_COUNT = /^(\d{5})(?:\.\d+)?$/

/** `YYYY-MM-DD` for a day that exists in the years a tune can hold, or null. */
function isoDate(year: number, month: number, day: number): string | null {
  if (year < FIRST_YEAR || year > LAST_YEAR) return null
  const date = new Date(Date.UTC(year, month - 1, day))
  if (date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day) return null
  return date.toISOString().slice(0, 10)
}

interface NumericDate {
  dayFirst: string | null
  monthFirst: string | null
}

/** Read two numbers and a year in both orders, or return null for any other text. */
function readNumericDate(text: string): NumericDate | null {
  const match = TWO_NUMBERS_AND_YEAR.exec(text)
  if (!match) return null
  const [first, second, year] = [Number(match[1]), Number(match[3]), Number(match[4])]
  return {
    dayFirst: isoDate(year, second, first),
    monthFirst: isoDate(year, first, second),
  }
}

/** The one order that every date of the column agrees on, or null when none or both are there. */
export function findDateOrder(texts: readonly string[]): DateOrder | null {
  const orders = new Set<DateOrder>()
  for (const text of texts) {
    const date = readNumericDate(text)
    if (date?.dayFirst && !date.monthFirst) orders.add('day_first')
    if (date?.monthFirst && !date.dayFirst) orders.add('month_first')
  }
  const [order] = orders
  return orders.size === 1 && order ? order : null
}

/** Read a text as the count of days that a spreadsheet stores for a date, `YYYY-MM-DD`. */
export function readDayCount(text: string, date1904: boolean): string | null {
  const days = DAY_COUNT.exec(text)?.[1]
  if (days === undefined) return null
  const start = date1904 ? DAY_ZERO_1904 : DAY_ZERO_1900
  const date = new Date(start + Number(days) * DAY_MS)
  return isoDate(date.getUTCFullYear(), date.getUTCMonth() + 1, date.getUTCDate())
}

/** Read a text as a date, `YYYY-MM-DD`. `order` settles a date such as `5/1/2019`. */
export function readDate(text: string, order: DateOrder | null, date1904: boolean): string | null {
  const numeric = readNumericDate(text)
  if (numeric) {
    const { dayFirst, monthFirst } = numeric
    if (!dayFirst || !monthFirst || dayFirst === monthFirst) return dayFirst ?? monthFirst
    return order && (order === 'day_first' ? dayFirst : monthFirst)
  }

  const yearFirst = YEAR_FIRST.exec(text)
  if (yearFirst) return isoDate(Number(yearFirst[1]), Number(yearFirst[3]), Number(yearFirst[4]))

  const fromDayCount = readDayCount(text, date1904)
  if (fromDayCount) return fromDayCount

  const named = (year?: string, monthName?: string, day?: string) => {
    const month = MONTH_NUMBERS.get(lowerAscii(monthName ?? ''))
    return month === undefined ? null : isoDate(Number(year), month, Number(day))
  }
  const dayMonth = DAY_MONTH_YEAR.exec(text)
  if (dayMonth) return named(dayMonth[4], dayMonth[2] ?? dayMonth[3], dayMonth[1])
  const monthDay = MONTH_DAY_YEAR.exec(text)
  return monthDay && named(monthDay[3], monthDay[1], monthDay[2])
}
