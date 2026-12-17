import { CalendarDate } from '@internationalized/date'
import { useState } from 'react'
import {
  Calendar,
  CalendarCell,
  CalendarGrid,
  CalendarGridBody,
  CalendarGridHeader,
  CalendarHeaderCell,
  DateField,
  DateInput,
  DateSegment,
  Label,
} from 'react-aria-components'
import { TODAY } from '../partialDate'
import { useResetOnChange } from '../useResetOnChange'
import { EARLIEST_YEAR, storedText, type CalendarDay } from './calendarDay'
import { DateGridFooter, DateGridHeader } from './DateGridParts'
import { NO_ZOOM } from './TextField'

const DAY_CELL =
  't-body t-num flex size-(--target) cursor-default items-center justify-center rounded-full transition-colors duration-(--dur-short) ease-(--ease) hover:bg-tint-subtle data-[pressed]:bg-tint data-[today]:text-accent data-[today]:font-semibold data-[selected]:bg-accent-fill data-[selected]:text-on-accent-fill data-[selected]:font-semibold data-[disabled]:opacity-40 data-[disabled]:hover:bg-transparent data-[outside-month]:invisible'

const calendarDateOf = ({ year, month, day }: CalendarDay): CalendarDate =>
  new CalendarDate(year, month, day)

const calendarDayOf = ({ year, month, day }: CalendarDate): CalendarDay => ({ year, month, day })

const EARLIEST_DAY = new CalendarDate(EARLIEST_YEAR, 1, 1)

/**
 * The day, when it is whole, not after `latest`, and not before `EARLIEST_DAY`, else null. A year
 * typed with too few digits, such as 19 for 2019, reads as an early year that is never stored.
 */
const pickableDay = (day: CalendarDate | null, latest: CalendarDate): CalendarDate | null =>
  day !== null && day.compare(latest) <= 0 && day.compare(EARLIEST_DAY) >= 0 ? day : null

/**
 * A date picked from a month grid, or typed into the field above it, with Today and Clear Date
 * under it. Days after `latest`, or before the year `EARLIEST_YEAR`, cannot be picked. The grid
 * opens on `value`, else on `opensOn` or `latest`. A new `value`, such as a day the parent took
 * from `onPick`, shows in both.
 */
export function DateCalendar({
  label,
  value,
  latest,
  opensOn,
  autoFocus = false,
  canClear = value !== null,
  onPick,
  onClear,
  onDraft,
}: {
  /** The typed field's visible label, and the calendar's name. */
  label: string
  value: CalendarDay | null
  /** The latest day that can be picked, such as today where the device is. */
  latest: CalendarDay
  /** The month the grid shows while `value` is empty, such as a month kept from another view. */
  opensOn?: CalendarDay
  /** Focuses the typed field as the calendar mounts. */
  autoFocus?: boolean
  /**
   * Offers Clear Date, as for a date that differs across several items. Defaults to having a
   * date.
   */
  canClear?: boolean
  /** A day chosen: clicked or picked with Enter in the grid, typed and entered, or Today. */
  onPick: (day: CalendarDay) => void
  /** Leave out to offer no Clear Date. */
  onClear?: () => void
  /** The typed date as it changes: the day, while it is whole and can be picked, else null. */
  onDraft?: (day: CalendarDay | null) => void
}) {
  const valueDate = value && calendarDateOf(value)
  const latestDate = calendarDateOf(latest)
  const [typed, setTyped] = useState<CalendarDate | null>(valueDate)
  const [shown, setShown] = useState<CalendarDate>(valueDate ?? calendarDateOf(opensOn ?? latest))
  useResetOnChange(value && storedText(value), () => {
    setTyped(valueDate)
    if (valueDate) setShown(valueDate)
  })
  const pickable = pickableDay(typed, latestDate)
  const pick = (date: CalendarDate) => onPick(calendarDayOf(date))
  return (
    <div className="flex flex-col gap-3">
      <DateField
        value={typed}
        minValue={EARLIEST_DAY}
        maxValue={latestDate}
        autoFocus={autoFocus}
        validationBehavior="aria"
        // Segments are not text inputs, so Enter reaches here rather than a form or editor.
        // React Aria stops every key a field handler sees, so the rest, such as Escape for the
        // popover, must be passed on.
        onKeyDown={(event) => {
          if (event.key !== 'Enter' || !pickable) {
            event.continuePropagation()
            return
          }
          event.preventDefault()
          pick(pickable)
        }}
        onChange={(next) => {
          setTyped(next)
          const whole = pickableDay(next, latestDate)
          if (whole) setShown(whole)
          onDraft?.(whole && calendarDayOf(whole))
        }}
        className="flex flex-col gap-1"
      >
        <Label className="t-caption text-secondary">{label}</Label>
        <DateInput
          data-focus-host
          className={`bg-field t-body t-num ${NO_ZOOM} data-[invalid]:ring-danger flex min-h-(--size-regular) items-center rounded-(--radius) px-3 data-[invalid]:ring-2`}
        >
          {(segment) => (
            <DateSegment
              segment={segment}
              className="data-[placeholder]:text-secondary data-[focused]:bg-accent-fill data-[focused]:text-on-accent-fill rounded-[4px] px-px outline-none"
            />
          )}
        </DateInput>
      </DateField>
      <Calendar
        aria-label={label}
        value={valueDate}
        minValue={EARLIEST_DAY}
        maxValue={latestDate}
        focusedValue={shown}
        onFocusChange={setShown}
        onChange={pick}
      >
        <DateGridHeader previous={{ slot: 'previous' }} next={{ slot: 'next' }} />
        <CalendarGrid className="mt-2 border-collapse">
          <CalendarGridHeader>
            {(weekday) => (
              <CalendarHeaderCell className="t-caption text-secondary font-semibold">
                {weekday}
              </CalendarHeaderCell>
            )}
          </CalendarGridHeader>
          <CalendarGridBody>
            {(date) => <CalendarCell date={date} className={DAY_CELL} />}
          </CalendarGridBody>
        </CalendarGrid>
      </Calendar>
      <DateGridFooter
        now={{ label: TODAY, onPress: () => onPick(latest) }}
        canClear={canClear}
        onClear={onClear}
      />
    </div>
  )
}
