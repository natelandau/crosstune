import { describe, expect, test } from 'vitest'
import { tuneRow, userTuneRow } from '../../test/rows'
import {
  catalogEntries,
  DEFAULT_FILTERS,
  filterCatalog,
  isFilterValue,
  type CatalogFilters,
  type Facet,
} from '../catalog/filters'
import { tuningKey } from '../../domain/instruments'
import { breakdowns } from './breakdowns'

// Spellings that differ by case, accents, normalization form, and outer whitespace, so every
// breakdown group gathers several of them.
const GENRES = ['Irish', 'irish', ' Írish ', 'ÍRISH', 'Old-time', 'old-time ', 'Cajun']
const TYPES = ['Reel', 'reel', 'REEL ', 'Jig', 'jig', 'Slip jig', 'Waltz', 'waltz']
const KEYS = ['D', 'd', ' D', 'G', 'g', 'A', 'Bb', 'bb']
const MODES = ['major', 'Major', 'MAJOR ', 'dorian', 'Dorian', 'mixolydian', 'Mixólydian']
const TIME_SIGNATURES = ['4/4', '2/4', '6/8', '3/4', '9/8'] as const
const TUNINGS = ['GDAE', 'gdae', ' GDAE', 'AEAE', 'aeae', 'Calico (AEAC#)']

const COMPOSERS = [
  'Ed Haley',
  'ed haley',
  ' Ed Haley ',
  'Traditional',
  'traditional',
  'Tommy Jarrell',
]
const LEARNED_FROM = ['Kevin', 'kevin ', 'Bruce', 'Bruce Molsky', ' bruce ']

const tunes = Array.from({ length: 40 }, (_, i) =>
  tuneRow(`t${i}`, `Tune ${i}`, {
    genre: GENRES[i % GENRES.length],
    // Some tunes hold two composers, so a name counts on every tune that lists it.
    composer_names: [
      COMPOSERS[(i * 5) % COMPOSERS.length]!,
      ...(i % 4 === 0 ? [COMPOSERS[(i * 5 + 3) % COMPOSERS.length]!] : []),
    ],
    tune_type: TYPES[(i * 3) % TYPES.length],
    time_signature: TIME_SIGNATURES[(i * 2) % TIME_SIGNATURES.length],
    key: KEYS[(i * 5) % KEYS.length],
    modes: [MODES[i % MODES.length]!, MODES[(i * 2 + 1) % MODES.length]!],
    tunings: { violin: { tuning: TUNINGS[(i * 7) % TUNINGS.length] } },
  }),
)
const userTunes = tunes.map((tune, i) =>
  userTuneRow(`u-${tune.id}`, tune.id, {
    learned_from_names: [
      LEARNED_FROM[(i * 3) % LEARNED_FROM.length]!,
      ...(i % 3 === 0 ? [LEARNED_FROM[(i * 3 + 1) % LEARNED_FROM.length]!] : []),
    ],
  }),
)
const entries = catalogEntries(tunes, userTunes, new Set())
const stats = breakdowns(
  tunes.map((tune, i) => ({ tune, userTune: userTunes[i]! })),
  ['violin'],
)

function shown(patch: Partial<CatalogFilters>): number {
  return filterCatalog(entries, { ...DEFAULT_FILTERS, ...patch }).length
}

const facetValues: [Facet, { value: string; count: number }][] = [
  ...stats.tune_type.map((value) => ['tune_type', value] as [Facet, typeof value]),
  ...stats.genre.map((value) => ['genre', value] as [Facet, typeof value]),
  ...stats.time_signature.map((value) => ['time_signature', value] as [Facet, typeof value]),
  ...stats.composer.map((value) => ['composer', value] as [Facet, typeof value]),
  ...stats.learned_from.map((value) => ['learned_from', value] as [Facet, typeof value]),
  ...stats.tunings.flatMap(({ instrument, values }) =>
    values.map((value) => [tuningKey(instrument as 'violin'), value] as [Facet, typeof value]),
  ),
]

describe('every stats value opens exactly the tunes it counted', () => {
  test.each(facetValues)('%s %o', (facet, { value, count }) => {
    expect(isFilterValue(facet, value)).toBe(true)
    expect(shown({ [facet]: value })).toBe(count)
  })

  test.each(stats.key.map((row) => [row.key, row]))('key %s and its modes', (_key, row) => {
    expect(shown({ key: row.key })).toBe(row.count)
    for (const { value, count } of row.modes)
      expect(shown({ key: row.key, mode: value })).toBe(count)
  })
})
