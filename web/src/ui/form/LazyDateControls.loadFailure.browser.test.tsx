import { expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { renderWithProviders } from '../../test/render'
import { SOMETHING_WENT_WRONG } from '../useAction'
import { DateRow } from './DateRow'
import { Group } from './Group'

// Its own file, since the mock and the remembered failed import last for the whole file.
vi.mock('./DateCalendar', () => {
  throw new Error('the calendar chunk failed to load')
})

it('keeps the app up and says so in the editor when the calendar fails to load', async () => {
  const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
  renderWithProviders(
    <>
      <p>The page</p>
      <Group>
        <DateRow label="Start" value={null} text={null} onChange={() => {}} />
      </Group>
    </>,
  )
  await page.getByRole('button', { name: /Start/ }).click()
  await expect
    .element(page.getByRole('dialog', { name: 'Start' }).getByRole('alert'))
    .toHaveTextContent(SOMETHING_WENT_WRONG)
  await expect.element(page.getByText('The page')).toBeVisible()
  expect(warn.mock.calls.some(([message]) => String(message).includes('DateCalendar'))).toBe(true)
})
