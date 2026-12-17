import { useState } from 'react'
import { ListBox, ListBoxItem } from 'react-aria-components'
import {
  NEXT_YEAR,
  NEXT_YEARS,
  PREVIOUS_YEAR,
  PREVIOUS_YEARS,
  THIS_MONTH,
  THIS_YEAR,
} from '../partialDate'
import { useResetOnChange } from '../useResetOnChange'
import { EARLIEST_YEAR, type CalendarDay } from './calendarDay'
import { DateGridFooter, DateGridHeader } from './DateGridParts'

const YEARS_PER_PAGE = 12

const CELL =
  't-body t-num flex min-h-(--target) cursor-default items-center justify-center rounded-(--radius) outline-none transition-colors duration-(--dur-short) ease-(--ease) hover:bg-tint-subtle data-[pressed]:bg-tint data-[focus-visible]:ring-2 data-[focus-visible]:ring-accent data-[selected]:bg-accent-fill data-[selected]:text-on-accent-fill data-[selected]:font-semibold data-[disabled]:opacity-40 data-[disabled]:hover:bg-transparent'

const SHORT_MONTH = new Intl.DateTimeFormat(undefined, { month: 'short', timeZone: 'UTC' })
const MONTH_AND_YEAR = new Intl.DateTimeFormat(undefined, {
  month: 'long',
  year: 'numeric',
  timeZone: 'UTC',
})

interface GridCell {
  id: number
  /** What the cell shows. */
  text: string
  /** The full accessible name, such as a month with its year. */
  name: string
  disabled: boolean
}

interface PageArrow {
  'aria-label': string
  isDisabled: boolean
  onPress: () => void
}

/**
 * A page of cells to pick one from, under a heading with arrows to page it, and over a footer
 * with the action that picks now and Clear Date.
 */
function PeriodGrid({
  label,
  heading,
  previous,
  next,
  cells,
  selected,
  autoFocus,
  onPick,
  now,
  onClear,
  canClear,
}: {
  label: string
  heading: string
  previous: PageArrow
  next: PageArrow
  cells: GridCell[]
  selected: number | null
  autoFocus: boolean
  onPick: (id: number) => void
  now: { label: string; onPress: () => void }
  /** Leave out to offer no Clear Date. */
  onClear?: () => void
  canClear: boolean
}) {
  return (
    <div className="flex flex-col gap-3">
      <DateGridHeader heading={heading} numeric previous={previous} next={next} />
      <ListBox
        aria-label={label}
        layout="grid"
        selectionMode="single"
        disallowEmptySelection
        // Escape belongs to the editor around the grid, which closes with nothing saved.
        escapeKeyBehavior="none"
        autoFocus={autoFocus}
        items={cells}
        selectedKeys={selected === null ? [] : [selected]}
        disabledKeys={cells.filter((cell) => cell.disabled).map((cell) => cell.id)}
        onSelectionChange={(keys) => {
          const [key] = keys === 'all' ? [] : keys
          if (typeof key === 'number') onPick(key)
        }}
        className="grid grid-cols-3 gap-1"
      >
        {(cell) => (
          <ListBoxItem id={cell.id} textValue={cell.name} aria-label={cell.name} className={CELL}>
            {cell.text}
          </ListBoxItem>
        )}
      </ListBox>
      <DateGridFooter now={now} canClear={canClear} onClear={onClear} />
    </div>
  )
}

/** The year a grid shows, moved to the value's year whenever the value changes. */
function useShownYear(valueYear: number | null, fallback: number) {
  const [shown, setShown] = useState(valueYear ?? fallback)
  useResetOnChange(valueYear, () => {
    if (valueYear !== null) setShown(valueYear)
  })
  return [shown, setShown] as const
}

/**
 * A month picked from a year's twelve, with the year above them and arrows to change it, and
 * This Month and Clear Date under them. Months after `latest` cannot be picked.
 */
export function MonthGrid({
  label,
  value,
  latest,
  autoFocus = false,
  canClear = value !== null,
  onPick,
  onClear,
}: {
  /** The grid's accessible name. */
  label: string
  /** The year to open on, and the chosen month in it, if any. */
  value: { year: number; month: number | null } | null
  /** The latest day that can be picked; its month is the latest month. */
  latest: CalendarDay
  /** Focuses the chosen month, or the first, as the grid mounts. */
  autoFocus?: boolean
  canClear?: boolean
  onPick: (year: number, month: number) => void
  /** Leave out to offer no Clear Date. */
  onClear?: () => void
}) {
  const [year, setYear] = useShownYear(value?.year ?? null, latest.year)
  const cells = Array.from({ length: 12 }, (_, index): GridCell => {
    const month = index + 1
    const date = Date.UTC(year, index)
    return {
      id: month,
      text: SHORT_MONTH.format(date),
      name: MONTH_AND_YEAR.format(date),
      disabled: year > latest.year || (year === latest.year && month > latest.month),
    }
  })
  return (
    <PeriodGrid
      label={label}
      heading={String(year)}
      previous={{
        'aria-label': PREVIOUS_YEAR,
        isDisabled: year <= EARLIEST_YEAR,
        onPress: () => setYear(year - 1),
      }}
      next={{
        'aria-label': NEXT_YEAR,
        isDisabled: year >= latest.year,
        onPress: () => setYear(year + 1),
      }}
      cells={cells}
      selected={value?.year === year ? value.month : null}
      autoFocus={autoFocus}
      onPick={(month) => onPick(year, month)}
      now={{ label: THIS_MONTH, onPress: () => onPick(latest.year, latest.month) }}
      onClear={onClear}
      canClear={canClear}
    />
  )
}

/**
 * A year picked from a page of twelve, with arrows to move by twelve, and This Year and Clear
 * Date under them. Years after `latest` cannot be picked.
 */
export function YearGrid({
  label,
  value,
  latest,
  autoFocus = false,
  canClear = value !== null,
  onPick,
  onClear,
}: {
  /** The grid's accessible name. */
  label: string
  value: number | null
  /** The latest day that can be picked; its year is the latest year. */
  latest: CalendarDay
  /** Focuses the chosen year, or the first, as the grid mounts. */
  autoFocus?: boolean
  canClear?: boolean
  onPick: (year: number) => void
  /** Leave out to offer no Clear Date. */
  onClear?: () => void
}) {
  const [shown, setShown] = useShownYear(value, latest.year)
  const first = shown - (shown % YEARS_PER_PAGE)
  const last = first + YEARS_PER_PAGE - 1
  const cells = Array.from({ length: YEARS_PER_PAGE }, (_, index): GridCell => {
    const year = first + index
    return {
      id: year,
      text: String(year),
      name: String(year),
      disabled: year > latest.year || year < EARLIEST_YEAR,
    }
  })
  return (
    <PeriodGrid
      label={label}
      heading={`${first} – ${last}`}
      previous={{
        'aria-label': PREVIOUS_YEARS,
        isDisabled: first <= EARLIEST_YEAR,
        onPress: () => setShown(first - YEARS_PER_PAGE),
      }}
      next={{
        'aria-label': NEXT_YEARS,
        isDisabled: last >= latest.year,
        onPress: () => setShown(first + YEARS_PER_PAGE),
      }}
      cells={cells}
      selected={value !== null && value >= first && value <= last ? value : null}
      autoFocus={autoFocus}
      onPick={onPick}
      now={{ label: THIS_YEAR, onPress: () => onPick(latest.year) }}
      onClear={onClear}
      canClear={canClear}
    />
  )
}
