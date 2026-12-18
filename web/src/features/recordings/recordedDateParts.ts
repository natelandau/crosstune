import type { RecordingPrecision } from '../../api/vocabulary'
import { RECORDED_AT_LEEWAY_MS, type RecordedDatePatch } from '../../commands/recordings'
import type { CalendarDay } from '../../ui/form/calendarDay'
import { isFullYear, NO_DATE, type DateParts } from '../../ui/partialDate'

export interface StoredDate {
  recorded_at: string | null
  recorded_precision: RecordingPrecision | null
}

/** A recorded date to save: both parts, never empty. */
export type RecordedDate = Extract<RecordedDatePatch, { recorded_at: string }>

/** The views of the Recorded editor: a day on the calendar, a month, or only a year. */
export type RecordedChoice = 'day' | 'month' | 'year'

/** A partial date is read in UTC, where it is stored; a recording reads as the day it shows. */
export function partsOf(at: string | null, precision: RecordingPrecision | null): DateParts {
  if (!at || !precision) return NO_DATE
  const date = new Date(at)
  if (Number.isNaN(date.getTime())) return NO_DATE
  const local = precision === 'time'
  const year = local ? date.getFullYear() : date.getUTCFullYear()
  const month = (local ? date.getMonth() : date.getUTCMonth()) + 1
  const day = local ? date.getDate() : date.getUTCDate()
  return {
    year: String(year),
    month: precision === 'year' ? '' : String(month),
    day: precision === 'year' || precision === 'month' ? '' : String(day),
  }
}

/** The view the Recorded editor opens on: the stored precision, with a time or no date on Day. */
export function recordedChoiceOf(precision: RecordingPrecision | null): RecordedChoice {
  return precision === 'year' || precision === 'month' ? precision : 'day'
}

/** The parts a switch to another view keeps: no more exact than the view shows. */
export function switchedParts(parts: DateParts, to: RecordedChoice): DateParts {
  switch (to) {
    case 'year':
      return { year: parts.year, month: '', day: '' }
    case 'month':
      return { ...parts, day: '' }
    case 'day':
      return parts
  }
}

/**
 * The month the Day view's calendar opens on: the kept month, January of a kept year alone, or
 * undefined with no year, to open on today.
 */
export function calendarMonthOf({ year, month }: DateParts): CalendarDay | undefined {
  return year ? { year: Number(year), month: Number(month) || 1, day: 1 } : undefined
}

/** The date to store at the most specific part given, or null when it cannot be stored. */
function partialDate(parts: DateParts): RecordedDate | null {
  if (!isFullYear(parts.year)) return null
  const start = new Date(0)
  // setUTCFullYear, unlike Date.UTC, never reads a year below 100 as 19xx.
  start.setUTCFullYear(
    Number(parts.year),
    parts.month ? Number(parts.month) - 1 : 0,
    Number(parts.day || 1),
  )
  if (start.getTime() > Date.now() + RECORDED_AT_LEEWAY_MS) return null
  return {
    recorded_at: start.toISOString(),
    recorded_precision: parts.day ? 'day' : parts.month ? 'month' : 'year',
  }
}

/**
 * What the Recorded editor saves for `parts` in the `choice` view, or null while the view has
 * nothing picked. A recording with an exact time keeps its local time of day on a new day.
 */
export function recordedDraft(
  parts: DateParts,
  choice: RecordedChoice,
  stored: StoredDate,
): RecordedDate | null {
  if (!parts[choice]) return null
  if (choice === 'day' && stored.recorded_precision === 'time' && stored.recorded_at) {
    const at = new Date(stored.recorded_at)
    at.setFullYear(Number(parts.year), Number(parts.month) - 1, Number(parts.day))
    return { recorded_at: at.toISOString(), recorded_precision: 'time' }
  }
  return partialDate(parts)
}
