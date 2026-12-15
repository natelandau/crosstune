import type { CalendarDay } from './calendarDay'
import { expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { typeDate } from '../../test/dateField'
import { renderWithProviders } from '../../test/render'
import { CLEAR_DATE, TODAY } from '../partialDate'
import { DateCalendar } from './DateCalendar'

const LABEL = 'Date'
const LATEST = { year: 2026, month: 9, day: 20 }

const LONG_DATE = new Intl.DateTimeFormat(undefined, { dateStyle: 'long', timeZone: 'UTC' })
/** A day's cell, found by the full date it is named by. */
const day = (date: CalendarDay) =>
  page.getByRole('grid').getByRole('button', {
    name: new RegExp(LONG_DATE.format(Date.UTC(date.year, date.month - 1, date.day))),
  })

function mount(value: CalendarDay | null = { year: 2026, month: 9, day: 10 }) {
  const onPick = vi.fn<(day: CalendarDay) => void>()
  const onClear = vi.fn<() => void>()
  const onDraft = vi.fn<(day: CalendarDay | null) => void>()
  renderWithProviders(
    <DateCalendar
      label={LABEL}
      value={value}
      latest={LATEST}
      autoFocus
      onPick={onPick}
      onClear={onClear}
      onDraft={onDraft}
    />,
    { density: 'pointer' },
  )
  return { onPick, onClear, onDraft }
}

it('picks a clicked day, and refuses a day after the latest', async () => {
  const { onPick } = mount()
  await expect.element(page.getByRole('grid', { name: /September 2026/ })).toBeVisible()
  await expect
    .element(day({ year: 2026, month: 9, day: 21 }))
    .toHaveAttribute('aria-disabled', 'true')
  await day({ year: 2026, month: 9, day: 14 }).click()
  await expect.poll(() => onPick.mock.calls).toEqual([[{ year: 2026, month: 9, day: 14 }]])
})

it('opens on today when the field is empty', async () => {
  mount(null)
  await expect.element(page.getByRole('grid', { name: /September 2026/ })).toBeVisible()
})

it('moves through the days with the arrow keys and picks with Enter', async () => {
  const { onPick } = mount()
  day({ year: 2026, month: 9, day: 10 }).element().focus()
  await userEvent.keyboard('{ArrowRight}{ArrowDown}{Enter}')
  await expect.poll(() => onPick.mock.calls).toEqual([[{ year: 2026, month: 9, day: 18 }]])
})

it.each([
  ['a whole date', { year: 2026, month: 9, day: 14 }, { year: 2026, month: 9, day: 14 }],
  ['a date after the latest', { year: 2026, month: 9, day: 25 }, null],
  ['a year of too few digits', { year: 19, month: 3, day: 14 }, null],
] as const)(
  'picks %s typed into the focused field on Enter only if it can be',
  async (_, typed, picked) => {
    const { onPick, onDraft } = mount(null)
    await expect
      .element(page.getByRole('group', { name: LABEL }).getByRole('spinbutton').first())
      .toHaveFocus()
    await typeDate(page.getByRole('group', { name: LABEL }), typed)
    await expect.poll(() => onDraft.mock.calls.at(-1)).toEqual([picked])
    await userEvent.keyboard('{Enter}')
    if (picked) await expect.poll(() => onPick.mock.calls).toEqual([[picked]])
    else expect(onPick).not.toHaveBeenCalled()
  },
)

it('picks today, and clears', async () => {
  const { onPick, onClear } = mount()
  await page.getByRole('button', { name: TODAY }).click()
  await expect.poll(() => onPick.mock.calls).toEqual([[LATEST]])
  await page.getByRole('button', { name: CLEAR_DATE }).click()
  await expect.poll(() => onClear.mock.calls).toHaveLength(1)
})
