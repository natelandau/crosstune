import { describe, expect, it } from 'vitest'
import { addDays } from './calendar'
import {
  activityDayDetail,
  averageLine,
  changeLine,
  dayDetail,
  formatRecordingLength,
  formatTimePlaying,
  hourCellDetail,
  measureUnitLine,
  periodHeaderLabel,
  periodScope,
  seriesScope,
  summarySentence,
  onThisDayLine,
  scansLine,
  showAllLabel,
  countsLine,
  valueLabel,
  weekMonthLabels,
} from './copy'
import type { ActivityDay, Day } from './types'

describe('weekMonthLabels', () => {
  it('labels the week holding each 1st and leaves the rest blank', () => {
    const days = Array.from({ length: 35 }, (_, i) => ({ date: addDays('2026-08-30', i) }))
    expect(weekMonthLabels(days)).toEqual(['Sep', null, null, null, 'Oct'])
  })

  it('labels a partial last week that holds a 1st', () => {
    const days = Array.from({ length: 26 }, (_, i) => ({ date: addDays('2026-09-06', i) }))
    expect(weekMonthLabels(days)).toEqual([null, null, null, 'Oct'])
  })
})

describe('scansLine', () => {
  it('counts scans and the tunes holding them, singular at one', () => {
    expect(scansLine(86, 41)).toBe('86 scans across 41 tunes')
    expect(scansLine(1, 1)).toBe('1 scan across 1 tune')
  })
})

describe('countsLine', () => {
  it('names lists and links, and adds scans only once there are any', () => {
    expect(countsLine({ lists: 3, links: 1200, scans: 0, scan_tunes: 0 })).toBe(
      'Lists 3 · Links 1,200',
    )
    expect(countsLine({ lists: 0, links: 4, scans: 86, scan_tunes: 41 })).toBe(
      'Lists 0 · Links 4 · 86 scans across 41 tunes',
    )
  })
})

describe('valueLabel and showAllLabel', () => {
  it('count in tunes and group thousands', () => {
    expect(valueLabel('Irish', 1)).toBe('Irish, 1 tune')
    expect(valueLabel('Reel', 1200)).toBe('Reel, 1,200 tunes')
    expect(showAllLabel(12)).toBe('Show all 12')
    expect(showAllLabel(1200)).toBe('Show all 1,200')
  })
})

describe('dayDetail', () => {
  const day: Day = {
    date: '2026-03-14',
    music_ms: 0,
    plays: 12,
    practice_sessions: 2,
    scan_views: 3,
    tunes_added: 3,
    recordings: 0,
    status_changes: 0,
    level: 2,
  }

  it('puts scans viewed after practice sessions and before tunes added', () => {
    expect(dayDetail(day, '2026-10-04')).toBe(
      'Mar 14 · 12 plays · 2 practice sessions · 3 scans viewed · 3 tunes added',
    )
  })

  it('reads one scan viewed in the singular and leaves out a day without any', () => {
    expect(
      dayDetail(
        { ...day, plays: 0, practice_sessions: 0, scan_views: 1, tunes_added: 0 },
        '2026-10-04',
      ),
    ).toBe('Mar 14 · 1 scan viewed')
    expect(dayDetail({ ...day, scan_views: 0 }, '2026-10-04')).not.toContain('scan')
  })
})

describe('onThisDayLine', () => {
  it('says a recording was added, since it counts on the day it was added', () => {
    const line = { kind: 'recording' as const, id: 'r1', years: 1 }
    expect(onThisDayLine(line, 'Cluck Old Hen')).toBe(
      'One year ago you added a recording of Cluck Old Hen',
    )
    expect(onThisDayLine({ ...line, years: 3 }, 'Cluck Old Hen')).toBe(
      '3 years ago you added a recording of Cluck Old Hen',
    )
    expect(onThisDayLine(line, null)).toBe('One year ago you added a recording')
  })
})

describe('formatTimePlaying and formatRecordingLength', () => {
  it.each([
    [42 * 60_000 + 59_000, '42 min', '42:59'],
    [3 * 3_600_000 + 12 * 60_000 + 5_000, '3 h 12 m', '3:12:05'],
    [65_000, '1 min', '1:05'],
  ])('reads %i ms as %s and %s', (ms, playing, length) => {
    expect(formatTimePlaying(ms)).toBe(playing)
    expect(formatRecordingLength(ms)).toBe(length)
  })
})

describe('changeLine', () => {
  it.each([
    ['tunes_added', 60, 48, '▲ 12 vs 2025'],
    ['recordings', 34, 37, '▼ 3 vs 2025'],
    ['time_playing', 4 * 3_600_000, 50 * 60_000, '▲ 3 h 10 m vs 2025'],
    ['tunes_added', 5, 5, '0 vs 2025'],
    ['time_playing', 30_000, 0, '0 vs 2025'],
  ] as const)('reads %s %i against %i as %s', (measure, value, previous, line) => {
    expect(changeLine(measure, value, previous, 2025)).toBe(line)
  })
})

describe('measureUnitLine, seriesScope, and averageLine', () => {
  it('reads one item in the singular and a month or a year as its scope', () => {
    expect(measureUnitLine('tunes_added', 48, 'in 2026')).toBe('tunes added in 2026')
    expect(measureUnitLine('recordings', 1, seriesScope('2026-03'))).toBe(
      'recording made in Mar 2026',
    )
    expect(measureUnitLine('time_playing', 1, seriesScope('2025'))).toBe(
      'playing your recordings in 2025',
    )
  })

  it('rounds the average to one decimal place', () => {
    expect(averageLine('tunes_added', 4)).toBe('Average 4 tunes added')
    expect(averageLine('tunes_learned', 1.04)).toBe('Average 1 tune learned')
    expect(averageLine('recordings', 2.46)).toBe('Average 2.5 recordings made')
  })
})

describe('periodHeaderLabel and periodScope', () => {
  it('names the current year, a past year, and All time from its first month', () => {
    const today = '2026-10-04'
    expect(periodHeaderLabel({ kind: 'year', year: 2026 }, today, '2024-08')).toBe(
      'January 1 to today',
    )
    expect(periodHeaderLabel({ kind: 'year', year: 2025 }, today, '2024-08')).toBe(
      'January to December',
    )
    expect(periodHeaderLabel({ kind: 'all_time' }, today, '2024-08')).toBe('Since August 2024')
    expect(periodHeaderLabel({ kind: 'all_time' }, today, null)).toBe('Since October 2026')
    expect(periodScope({ kind: 'all_time' }, '2024-08', today)).toBe('since August 2024')
    expect(periodScope({ kind: 'year', year: 2025 }, '2024-08', today)).toBe('in 2025')
  })
})

describe('summarySentence', () => {
  it('lists each part, zeros included, and leaves out learned without learning', () => {
    expect(summarySentence({ lead: 'In 2026', added: 48, learned: 19, recordings: 37 })).toBe(
      'In 2026 you added 48 tunes, learned 19, and made 37 recordings.',
    )
    expect(
      summarySentence({ lead: 'Since August 2024', added: 1, learned: null, recordings: 0 }),
    ).toBe('Since August 2024 you added 1 tune and made 0 recordings.')
  })
})

describe('hourCellDetail', () => {
  it.each([
    [6, 15, 'Sundays, 3 pm · 2 h 40 m'],
    [0, 0, 'Mondays, 12 am · 2 h 40 m'],
    [2, 12, 'Wednesdays, 12 pm · 2 h 40 m'],
  ])('reads weekday %i at hour %i as %s', (weekday, hour, line) => {
    expect(hourCellDetail(weekday, hour, 2 * 3_600_000 + 40 * 60_000)).toBe(line)
  })
})

describe('activityDayDetail', () => {
  const day: ActivityDay = {
    date: '2026-03-14',
    playing_ms: 42 * 60_000,
    recordings: 1,
    tunes_added: 2,
    status_changes: 0,
    scan_views: 0,
    weight_ms: 0,
    level: 2,
  }

  it('names the weekday, joins the nonzero parts, and adds the year outside today’s', () => {
    expect(activityDayDetail(day, '2026-10-04')).toBe(
      'Sat, Mar 14 · 42 min playing recordings · 1 recording made · 2 tunes added',
    )
    expect(activityDayDetail({ ...day, playing_ms: 0, tunes_added: 0 }, '2027-01-02')).toBe(
      'Sat, Mar 14, 2026 · 1 recording made',
    )
  })
})
