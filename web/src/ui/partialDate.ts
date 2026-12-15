/** A date known only in part: a year, a month in it, or a day. */

export const YEAR_LABEL = 'Year'
export const MONTH_LABEL = 'Month'
export const DAY_LABEL = 'Day'
export const CLEAR_DATE = 'Clear Date'
/** Picks today's date in a date field. */
export const TODAY = 'Today'
/** Picks the current month in a month grid. */
export const THIS_MONTH = 'This Month'
/** Picks the current year in a year grid. */
export const THIS_YEAR = 'This Year'
/** The arrows that page a month grid, or the stats period, by a year. */
export const PREVIOUS_YEAR = 'Previous Year'
export const NEXT_YEAR = 'Next Year'
/** The arrows that page a year grid by twelve years. */
export const PREVIOUS_YEARS = 'Previous 12 Years'
export const NEXT_YEARS = 'Next 12 Years'

/** A date a part at a time; an empty part is not given. */
export interface DateParts {
  year: string
  month: string
  day: string
}

export const NO_DATE: DateParts = { year: '', month: '', day: '' }

const FOUR_DIGITS = /^[1-9]\d{3}$/

export function isFullYear(year: string): boolean {
  return FOUR_DIGITS.test(year)
}
