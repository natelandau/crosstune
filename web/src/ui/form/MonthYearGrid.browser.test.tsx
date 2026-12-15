import { expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { renderWithProviders } from '../../test/render'
import { NEXT_YEARS, PREVIOUS_YEARS } from '../partialDate'
import { MonthGrid, YearGrid } from './MonthYearGrid'

const LABEL = 'Recorded'
const LATEST = { year: 2026, month: 10, day: 4 }

const MONTH_NAME = new Intl.DateTimeFormat(undefined, {
  month: 'long',
  year: 'numeric',
  timeZone: 'UTC',
})
const month = (year: number, month: number) =>
  page.getByRole('option', { name: MONTH_NAME.format(Date.UTC(year, month - 1)), exact: true })
const year = (value: number) => page.getByRole('option', { name: String(value), exact: true })

function mountMonths(value: { year: number; month: number | null }) {
  const onPick = vi.fn<(year: number, month: number) => void>()
  renderWithProviders(
    <MonthGrid
      label={LABEL}
      value={value}
      latest={LATEST}
      autoFocus
      onPick={onPick}
      onClear={() => {}}
    />,
    { density: 'pointer' },
  )
  return onPick
}

it('refuses a future month in the current year', async () => {
  const onPick = mountMonths({ year: 2026, month: 9 })
  await expect.element(month(2026, 11)).toHaveAttribute('aria-disabled', 'true')
  await month(2026, 11).click({ force: true })
  await month(2026, 3).click()
  expect(onPick.mock.calls).toEqual([[2026, 3]])
})

it('moves through the months with the arrow keys and picks with Enter', async () => {
  const onPick = mountMonths({ year: 2026, month: 5 })
  await expect.element(month(2026, 5)).toHaveFocus()
  await userEvent.keyboard('{ArrowLeft}{ArrowDown}{Enter}')
  await expect.poll(() => onPick.mock.calls.at(-1)).toEqual([2026, 7])
})

it('pages twelve years at a time and refuses a year after this one', async () => {
  const onPick = vi.fn<(year: number) => void>()
  renderWithProviders(
    <YearGrid label={LABEL} value={1998} latest={LATEST} onPick={onPick} onClear={() => {}} />,
    { density: 'pointer' },
  )
  await expect.element(year(1998)).toHaveAttribute('aria-selected', 'true')
  await page.getByRole('button', { name: NEXT_YEARS }).click()
  await page.getByRole('button', { name: NEXT_YEARS }).click()
  await expect.element(year(2027)).toHaveAttribute('aria-disabled', 'true')
  await expect.element(page.getByRole('button', { name: NEXT_YEARS })).toBeDisabled()
  await page.getByRole('button', { name: PREVIOUS_YEARS }).click()
  await year(2004).click()
  expect(onPick.mock.calls).toEqual([[2004]])
})
