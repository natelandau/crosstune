import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import {
  calendarMonthOf,
  partsOf,
  recordedChoiceOf,
  recordedDraft,
  switchedParts,
} from './recordedDateParts'
import { NO_DATE } from '../../ui/partialDate'

// West of UTC, a local read of a partial date lands in the period before it.
beforeEach(() => {
  vi.stubEnv('TZ', 'America/Los_Angeles')
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(new Date('2026-10-04T12:00:00.000Z'))
})

afterEach(() => {
  vi.useRealTimers()
  vi.unstubAllEnvs()
})

describe('partsOf', () => {
  it('reads a partial date in UTC, west of it', () => {
    // Proves the zone took: local time reads the stored instant as the year before.
    expect(new Date('1937-01-01T00:00:00Z').getFullYear()).toBe(1936)
    expect(partsOf('1937-01-01T00:00:00.000Z', 'year')).toEqual({
      year: '1937',
      month: '',
      day: '',
    })
    expect(partsOf('1998-05-01T00:00:00.000Z', 'month')).toEqual({
      year: '1998',
      month: '5',
      day: '',
    })
    expect(partsOf('1998-10-03T00:00:00.000Z', 'day')).toEqual({
      year: '1998',
      month: '10',
      day: '3',
    })
  })

  it('reads a recording as the local day it shows', () => {
    // 01:30 UTC on Oct 4 is still Oct 3 in Los Angeles.
    expect(partsOf('2026-10-04T01:30:00.000Z', 'time')).toEqual({
      year: '2026',
      month: '10',
      day: '3',
    })
  })

  it('reads an unknown date as no parts', () => {
    expect(partsOf(null, null)).toEqual(NO_DATE)
  })
})

it.each([
  ['time', 'day'],
  ['day', 'day'],
  [null, 'day'],
  ['month', 'month'],
  ['year', 'year'],
] as const)('opens a %s date on %s', (precision, choice) => {
  expect(recordedChoiceOf(precision)).toBe(choice)
})

describe('switchedParts', () => {
  const day = { year: '2026', month: '9', day: '24' }

  it.each([
    ['day', 'month', day, { year: '2026', month: '9', day: '' }],
    ['month', 'year', { year: '2026', month: '9', day: '' }, { year: '2026', month: '', day: '' }],
    ['year', 'month', { year: '1998', month: '', day: '' }, { year: '1998', month: '', day: '' }],
    ['month', 'day', { year: '1998', month: '5', day: '' }, { year: '1998', month: '5', day: '' }],
  ] as const)('keeps what %s to %s can keep', (_from, to, parts, kept) => {
    expect(switchedParts(parts, to)).toEqual(kept)
  })

  it.each([
    ['a month', { year: '1998', month: '5', day: '' }, { year: 1998, month: 5, day: 1 }],
    ['only a year', { year: '1998', month: '', day: '' }, { year: 1998, month: 1, day: 1 }],
    ['no date', NO_DATE, undefined],
  ] as const)('opens the Day view from %s on the month it keeps', (_, parts, opensOn) => {
    expect(calendarMonthOf(switchedParts(parts, 'day'))).toEqual(opensOn)
  })
})

describe('recordedDraft', () => {
  it.each([
    [
      'a year as UTC midnight on Jan 1',
      { year: '1998', month: '', day: '' },
      'year',
      { recorded_at: '1998-01-01T00:00:00.000Z', recorded_precision: 'year' },
    ],
    [
      'a month as UTC midnight on its first day',
      { year: '1998', month: '5', day: '' },
      'month',
      { recorded_at: '1998-05-01T00:00:00.000Z', recorded_precision: 'month' },
    ],
    [
      'a day as UTC midnight',
      { year: '1998', month: '10', day: '3' },
      'day',
      { recorded_at: '1998-10-03T00:00:00.000Z', recorded_precision: 'day' },
    ],
  ] as const)('stores %s', (_name, parts, choice, stored) => {
    const year = { recorded_at: '1998-01-01T00:00:00.000Z', recorded_precision: 'year' } as const
    expect(recordedDraft(parts, choice, year)).toEqual(stored)
  })

  it('keeps the local time of a recording whose day changes', () => {
    const at = new Date(2026, 8, 24, 11, 0).toISOString()
    expect(
      recordedDraft({ year: '2026', month: '9', day: '20' }, 'day', {
        recorded_at: at,
        recorded_precision: 'time',
      }),
    ).toEqual({
      recorded_at: new Date(2026, 8, 20, 11, 0).toISOString(),
      recorded_precision: 'time',
    })
  })

  it('drafts nothing while the chosen view has no pick', () => {
    const none = { recorded_at: null, recorded_precision: null }
    expect(recordedDraft({ year: '2026', month: '9', day: '' }, 'day', none)).toBeNull()
    expect(recordedDraft({ year: '2026', month: '', day: '' }, 'month', none)).toBeNull()
    expect(recordedDraft(NO_DATE, 'year', none)).toBeNull()
  })

  it('drafts nothing for a year not yet whole or a month not yet begun', () => {
    const none = { recorded_at: null, recorded_precision: null }
    expect(recordedDraft({ year: '20', month: '', day: '' }, 'year', none)).toBeNull()
    expect(recordedDraft({ year: '2026', month: '12', day: '' }, 'month', none)).toBeNull()
  })
})
