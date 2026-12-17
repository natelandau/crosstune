import { describe, expect, it } from 'vitest'
import { recordingRow } from '../../test/rows'
import {
  DEFAULT_RECORDINGS_FILTERS,
  filterRecordings,
  normalizeRecordingsFilters,
  recordingFilterChoices,
  type RecordingsFilters,
} from './recordingsFilters'

const recordings = [
  recordingRow('slippery', {
    source_name: 'Slippery-Hill',
    player_names: ['Tommy Jarrell', 'Fred Cockerham'],
    key: 'A',
  }),
  recordingRow('lesson', { source_name: 'slippery-hill ', player_names: ['Bruce'], key: 'D' }),
  recordingRow('jam', { source_name: 'Clifftop', player_names: ['tommy jarrell'] }),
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
      sources: ['Clifftop', 'Slippery-Hill'],
      players: ['Ásta', 'Bruce', 'Fred Cockerham', 'Tommy Jarrell'],
      keys: ['A', 'Bb', 'D', 'G'],
    })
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
        source: { kind: 'is', value: 'Clifftop' },
        players: { kind: 'any' },
        key: { kind: 'not_set' },
      },
    ],
  ])('reads %s', (_case, stored, expected) => {
    expect(normalizeRecordingsFilters(stored)).toEqual(expected)
  })
})
