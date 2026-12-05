import { describe, expect, test } from 'vitest'
import { rarities } from './breakdowns'
import { catalogEntries, computeStats, onThisDay } from './computeStats'
import type { OnThisDay, Rarity, Stats, StatsInput } from './types'

interface Fixture {
  input: StatsInput
  expected: Stats
  /** Today's anniversaries, which the Highlights row shows in the year of today and All time. */
  on_this_day: OnThisDay[]
  /** Today's rarities, which the Highlights row shows in the year of today and All time. */
  rarities: Rarity[]
}

// The Swift stats module reads the same files, so both clients agree to the byte.
const fixtures = import.meta.glob<Fixture>('../../../../fixtures/stats/*.json', {
  eager: true,
  import: 'default',
})

const cases = Object.entries(fixtures).map(
  ([path, fixture]) => [path.split('/').pop(), fixture] as const,
)

describe('computeStats', () => {
  test('finds the shared fixtures', () => {
    expect(cases.length).toBeGreaterThanOrEqual(13)
  })

  test.each(cases)('%s', (_name, fixture) => {
    const { input } = fixture
    expect(computeStats(input)).toEqual(fixture.expected)
    const entries = catalogEntries(input)
    const current = entries.filter((entry) => !entry.userTune.archived_at)
    const recordings = input.recordings.filter((recording) => !recording.deleted_at)
    expect(onThisDay(input, entries, recordings)).toEqual(fixture.on_this_day)
    expect(rarities(current, input.instruments)).toEqual(fixture.rarities)
  })
})
