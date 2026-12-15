import type { CalendarDay } from './calendarDay'
import { expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { pressPage } from '../../test/pressPage'
import { renderWithProviders } from '../../test/render'
import { DateRow } from './DateRow'
import { Group } from './Group'
import { typeDate } from '../../test/dateField'

const LABEL = 'Start'

it.each([
  ['Escape discards it', () => userEvent.keyboard('{Escape}'), []],
  [
    'a press outside keeps it',
    () => pressPage({ position: { x: 380, y: 830 } }),
    [[{ year: 2019, month: 3, day: 14 }]],
  ],
] as const)('closes the calendar on a typed date, where %s', async (_, leave, calls) => {
  const onChange = vi.fn<(day: CalendarDay | null) => void>()
  renderWithProviders(
    <Group>
      <DateRow label={LABEL} value={null} text={null} onChange={onChange} />
    </Group>,
    { density: 'pointer' },
  )
  const row = page.getByRole('button', { name: new RegExp(LABEL) })
  await row.click()
  const calendar = page.getByRole('dialog', { name: LABEL })
  await expect.element(calendar.getByRole('spinbutton').first()).toHaveFocus()
  await typeDate(calendar, { year: 2019, month: 3, day: 14 })
  await leave()
  await expect.element(calendar).not.toBeInTheDocument()
  expect(onChange.mock.calls).toEqual(calls)
})
