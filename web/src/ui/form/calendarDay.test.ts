import { afterEach, expect, it, vi } from 'vitest'
import { storedDay, storedText, todayIn } from './calendarDay'

afterEach(() => {
  vi.useRealTimers()
})

it.each([
  ['Pacific/Honolulu', '2026-12-14'],
  ['Asia/Tokyo', '2026-12-15'],
  ['UTC', '2026-12-15'],
])('reads the day in %s', (timeZone, day) => {
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(new Date('2026-12-15T09:00:00Z'))
  expect(storedText(todayIn(timeZone))).toBe(day)
})

it.each([
  ['2026-09-24', { year: 2026, month: 9, day: 24 }],
  ['2026-02-30', null],
  ['2026-9-24', null],
  ['', null],
  [null, null],
])('reads the stored day %s', (text, day) => {
  expect(storedDay(text)).toEqual(day)
})
