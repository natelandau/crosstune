import { describe, expect, it } from 'vitest'
import { NO_INSTRUMENTS } from '../settings/useInstruments'
import { byTuningKey, withInstrumentLabel } from '../../domain/instruments'
import { recordingRow } from '../../test/rows'
import { NOT_SET } from '../../ui/fieldCopy'
import {
  DEFAULT_RECORDINGS_FILTERS,
  filterRecordings,
  normalizeRecordingsFilters,
  recordingFilterChoices,
  recordingsFilterTokenLabel,
  recordingsFilterTokenName,
  visibleRecordingsFilters,
  type RecordingsFilters,
} from './recordingsFilters'

const recordings = [
  recordingRow('slippery', {
    source_name: 'Slippery-Hill',
    player_names: ['Tommy Jarrell', 'Fred Cockerham'],
    key: 'A',
    tunings: { violin: { tuning: 'Cross A (AEAE)' } },
  }),
  recordingRow('lesson', {
    source_name: 'slippery-hill ',
    player_names: ['Bruce'],
    key: 'D',
    tunings: { violin: { tuning: 'cross a (aeae)' } },
  }),
  recordingRow('jam', {
    source_name: 'Clifftop',
    player_names: ['tommy jarrell'],
    tunings: { five_string_banjo: { tuning: 'Sawmill (gDGCD)' } },
  }),
  recordingRow('bare', {}),
]

const ids = (filters: Partial<RecordingsFilters>) =>
  filterRecordings(recordings, { ...DEFAULT_RECORDINGS_FILTERS, ...filters }).map(
    (recording) => recording.id,
  )

describe('filterRecordings', () => {
  it.each<[string, Partial<RecordingsFilters>, string[]]>([
    ['every recording with nothing set', {}, ['slippery', 'lesson', 'jam', 'bare']],
    [
      'a source in any case or spacing',
      { source: { kind: 'is', value: 'SLIPPERY-HILL' } },
      ['slippery', 'lesson'],
    ],
    ['recordings with no source', { source: { kind: 'not_set' } }, ['bare']],
    [
      'any player in the list, case ignored',
      { players: { kind: 'is', value: 'Tommy Jarrell' } },
      ['slippery', 'jam'],
    ],
    [
      'a later player in the list',
      { players: { kind: 'is', value: 'fred cockerham' } },
      ['slippery'],
    ],
    ['recordings with no players', { players: { kind: 'not_set' } }, ['bare']],
    ['a key', { key: { kind: 'is', value: 'D' } }, ['lesson']],
    ['recordings with no key', { key: { kind: 'not_set' } }, ['jam', 'bare']],
    [
      'a violin tuning in any case',
      { 'tuning:violin': { kind: 'is', value: 'Cross A (AEAE)' } },
      ['slippery', 'lesson'],
    ],
    [
      'recordings with no violin tuning, whatever another instrument holds',
      { 'tuning:violin': { kind: 'not_set' } },
      ['jam', 'bare'],
    ],
    [
      'every set filter at once',
      { source: { kind: 'is', value: 'Slippery-Hill' }, key: { kind: 'is', value: 'A' } },
      ['slippery'],
    ],
  ])('keeps %s', (_case, filters, expected) => {
    expect(ids(filters)).toEqual(expected)
  })
})

describe('recordingFilterChoices', () => {
  it('offers each value once, sources and players A to Z, keys in key order', () => {
    expect(
      recordingFilterChoices([
        ...recordings,
        recordingRow('g', { key: 'G', player_names: ['Ásta'] }),
        recordingRow('bb', { key: 'Bb', source_name: '  ' }),
      ]),
    ).toEqual({
      source: ['Clifftop', 'Slippery-Hill'],
      players: ['Ásta', 'Bruce', 'Fred Cockerham', 'Tommy Jarrell'],
      key: ['A', 'Bb', 'D', 'G'],
      ...byTuningKey(() => []),
      'tuning:violin': ['Cross A (AEAE)'],
      'tuning:five_string_banjo': ['Sawmill (gDGCD)'],
    })
  })
})

describe("a set tuning filter's text", () => {
  it.each([
    ['a tuning', { kind: 'is', value: 'Cross A (AEAE)' }, 'Cross A (AEAE)'],
    ['no tuning', { kind: 'not_set' }, NOT_SET],
  ] as const)('names %s by its instrument, shown and spoken', (_case, pick, value) => {
    const named = withInstrumentLabel('violin', value, NO_INSTRUMENTS)
    expect(recordingsFilterTokenLabel('tuning:violin', pick, NO_INSTRUMENTS)).toBe(named)
    expect(recordingsFilterTokenName('tuning:violin', pick, NO_INSTRUMENTS)).toBe(named)
  })
})

describe('visibleRecordingsFilters', () => {
  it('offers a tuning only for each instrument played', () => {
    expect(visibleRecordingsFilters(new Set(['guitar', 'violin']))).toEqual([
      'source',
      'players',
      'key',
      'tuning:violin',
      'tuning:guitar',
    ])
  })
})

describe('normalizeRecordingsFilters', () => {
  it.each<[string, unknown, RecordingsFilters]>([
    ['nothing stored', undefined, DEFAULT_RECORDINGS_FILTERS],
    ['a retired source choice', 'slippery_hill', DEFAULT_RECORDINGS_FILTERS],
    [
      'stored picks, with an unreadable one as Any',
      {
        source: { kind: 'is', value: 'Clifftop' },
        players: { kind: 'is' },
        key: { kind: 'not_set' },
      },
      {
        ...DEFAULT_RECORDINGS_FILTERS,
        source: { kind: 'is', value: 'Clifftop' },
        key: { kind: 'not_set' },
      },
    ],
  ])('reads %s', (_case, stored, expected) => {
    expect(normalizeRecordingsFilters(stored)).toEqual(expected)
  })
})
