import { describe, expect, it } from 'vitest'
import type { Instrument } from '../../api/vocabulary'
import { addDays } from './calendar'
import {
  activityDayDetail,
  averageLine,
  changeLine,
  countPlays,
  howYouPlayHeadline,
  howYouPlayTiles,
  byPitchShift,
  loopName,
  speedRange,
  formatTimePlaying,
  hourCellDetail,
  measureUnitLine,
  periodHeaderLabel,
  periodScope,
  seriesScope,
  summarySentence,
  onThisDayLine,
  rarityLine,
  scansLine,
  catalogCountsLine,
  valueLabel,
  weekMonthLabels,
} from './copy'
import type { ActivityDay, PlayStats } from './types'

describe('rarityLine', () => {
  it('names the instrument of a rare tuning as its player does', () => {
    const rarity = {
      attribute: 'tuning',
      value: 'Sawmill (gDGCD)',
      instrument: 'five_string_banjo',
      tune_id: 't',
    } as const
    expect(rarityLine(rarity, new Set<Instrument>(['five_string_banjo']))).toBe(
      'Your only banjo tune in Sawmill (gDGCD)',
    )
  })
})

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

describe('catalogCountsLine', () => {
  it.each([
    [{ lists: 3, links: 1200, scans: 0, scan_tunes: 0, archived: 0 }, 'Lists 3 · Links 1,200'],
    [
      { lists: 0, links: 4, scans: 86, scan_tunes: 41, archived: 2 },
      'Links 4 · 86 scans across 41 tunes · 2 archived tunes, not counted above',
    ],
    [{ lists: 0, links: 0, scans: 0, scan_tunes: 0, archived: 0 }, ''],
  ])('lists only the nonzero counts: %o', (counts, line) => {
    expect(catalogCountsLine(counts)).toBe(line)
  })
})

describe('valueLabel', () => {
  it('counts in tunes and groups thousands', () => {
    expect(valueLabel('Irish', 1)).toBe('Irish, 1 tune')
    expect(valueLabel('Reel', 1200)).toBe('Reel, 1,200 tunes')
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

describe('formatTimePlaying', () => {
  it.each([
    [42 * 60_000 + 59_000, '42 min'],
    [3 * 3_600_000 + 12 * 60_000 + 5_000, '3 h 12 m'],
    [65_000, '1 min'],
  ])('reads %i ms as %s', (ms, playing) => {
    expect(formatTimePlaying(ms)).toBe(playing)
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

const NO_PLAY_STATS: PlayStats = {
  most_played_by_plays: [],
  speed: null,
  loops: null,
  keys: null,
  isolate: null,
  links: null,
  skipped: null,
}
const SPEED = (reached_full: number, below_full: number) => ({ reached_full, below_full, rows: [] })
const LOOPS = (loop_count: number) => ({ total_ms: 600_000, loop_count, rows: [] })
// Rows stop at 6, so a count above 6 checks that the copy reads `key_count`.
const KEYS = (count: number) => ({
  key_count: count,
  shifted_only: 0,
  rows: Array.from({ length: Math.min(count, 6) }, (_, i) => ({
    key: `K${i}`,
    ms: 1,
    shifted_ms: 0,
  })),
})
const ISOLATE = { sessions: 5, solo: 3, mute: 2, rows: [] }
const LINKS = { plays: 8, opened_externally: 1, rows: [{ service: 'youtube', plays: 8 }] }
const SKIPPED = { skipped: 4, rows: [{ tune_id: 't1', skipped: 4, plays: 9 }] }

describe('howYouPlayHeadline', () => {
  it.each([
    [
      'tunes up to full speed first',
      { speed: SPEED(4, 6), loops: LOOPS(3), keys: KEYS(7) },
      '4 tunes up to full speed',
    ],
    ['singular tune', { speed: SPEED(1, 1) }, '1 tune up to full speed'],
    [
      'loops when no tune reached full speed',
      { speed: SPEED(0, 2), loops: LOOPS(3), keys: KEYS(7) },
      '3 loops played',
    ],
    ['singular loop', { loops: LOOPS(1) }, '1 loop played'],
    ['keys when no loops', { speed: SPEED(0, 2), keys: KEYS(7) }, '7 keys'],
    ['singular key', { keys: KEYS(1) }, '1 key'],
    [
      'speed slowed down, none at full speed',
      { speed: SPEED(0, 2), isolate: ISOLATE },
      '2 tunes slowed down',
    ],
    ['singular tune slowed down', { speed: SPEED(0, 1) }, '1 tune slowed down'],
    [
      'isolate after speed',
      { isolate: ISOLATE, links: LINKS, skipped: SKIPPED },
      '5 times with Isolate',
    ],
    ['singular isolate time', { isolate: { ...ISOLATE, sessions: 1 } }, '1 time with Isolate'],
    ['links after isolate', { links: LINKS, skipped: SKIPPED }, '8 link plays'],
    ['singular link play', { links: { ...LINKS, plays: 1 } }, '1 link play'],
    ['skipped last', { skipped: SKIPPED }, '4 skips in lists'],
    ['singular skip', { skipped: { ...SKIPPED, skipped: 1 } }, '1 skip in lists'],
    ['nothing used', {}, null],
  ])('%s', (_name, parts, headline) => {
    expect(howYouPlayHeadline({ ...NO_PLAY_STATS, ...parts })).toBe(headline)
  })
})

describe('howYouPlayTiles', () => {
  it('leaves out unused tools and keeps the fixed order', () => {
    const tiles = howYouPlayTiles(
      { ...NO_PLAY_STATS, skipped: SKIPPED, links: LINKS, speed: SPEED(0, 3) },
      () => "Cooley's",
    )
    expect(tiles.map((tile) => [tile.kind, tile.value, tile.detail])).toEqual([
      ['speed', '3 tunes', 'slowed down'],
      ['links', '8 plays', 'Mostly YouTube'],
      ['skipped', '4 times', "Most often Cooley's"],
    ])
  })

  it('names an unknown link service as a link', () => {
    const links = { ...LINKS, rows: [{ service: 'vimeo', plays: 8 }] }
    const [tile] = howYouPlayTiles({ ...NO_PLAY_STATS, links }, () => null)
    expect(tile?.detail).toBe('Mostly Link')
  })

  it('omits the Skipped detail when the tune has no title', () => {
    const [tile] = howYouPlayTiles({ ...NO_PLAY_STATS, skipped: SKIPPED }, () => null)
    expect(tile?.detail).toBeNull()
  })
})

describe('loopName', () => {
  it.each([
    ['B part', 32_000, 48_000, 'B part'],
    [null, 32_000, 48_000, '0:32\u20130:48'],
    ['', 65_000, 600_000, '1:05\u201310:00'],
  ])('uses the label, else the time range: %s', (label, start, end, name) => {
    expect(loopName(label, start, end)).toBe(name)
  })
})

describe('countPlays', () => {
  it.each([
    [1, '1 play'],
    [48, '48 plays'],
    [1200, '1,200 plays'],
  ])('is singular only at one: %i', (n, text) => {
    expect(countPlays(n)).toBe(text)
  })
})

describe('speedRange', () => {
  it('draws the first and latest speed as a range', () => {
    expect(speedRange(60, 100)).toBe('60% \u2192 100%')
  })
})

describe('byPitchShift', () => {
  it.each([
    [3_600_000, '1 h by pitch shift'],
    [9_000_000, '2 h 30 m by pitch shift'],
    [1_200_000, '20 min by pitch shift'],
  ])('drops zero minutes from whole hours: %i ms', (ms, text) => {
    expect(byPitchShift(ms)).toBe(text)
  })
})
