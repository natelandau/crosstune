import type { CalendarDay } from '../ui/form/calendarDay'
import { expect } from 'vitest'
import { userEvent, type Locator } from 'vitest/browser'

const SEGMENTS = ['month', 'day', 'year'] as const

/**
 * Types a day into the date field inside `scope` a segment at a time, so the test holds in any
 * locale's segment order, once the field has loaded. Focus ends in the field, where Enter picks
 * the day.
 */
export async function typeDate(scope: Locator, day: CalendarDay): Promise<void> {
  await expect.element(scope.getByRole('spinbutton').first()).toBeVisible()
  for (const type of SEGMENTS) {
    const segment = scope.element().querySelector<HTMLElement>(`[data-type="${type}"]`)
    if (!segment) throw new Error(`No ${type} segment in the date field; expected one`)
    segment.focus()
    await userEvent.keyboard(String(day[type]).padStart(type === 'year' ? 4 : 2, '0'))
  }
}
