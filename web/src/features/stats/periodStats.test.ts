import { describe, expect, test } from 'vitest'
import { computeStats } from './computeStats'
import { computePeriodStats, computeStatsOverview } from './periodStats'
import type { Period, PeriodStats, StatsInput, StatsOverview } from './types'

interface Fixture {
  input: StatsInput
  overview: StatsOverview
  periods: { period: Period; expected: PeriodStats }[]
}

// The Swift stats module reads the same files, so both clients agree to the byte.
const fixtures = import.meta.glob<Fixture>('../../../../fixtures/stats-period/*.json', {
  eager: true,
  import: 'default',
})

const cases = Object.entries(fixtures).map(
  ([path, fixture]) => [path.split('/').pop(), fixture] as const,
)

describe('computePeriodStats', () => {
  test('finds the shared fixtures', () => {
    expect(cases.length).toBeGreaterThanOrEqual(28)
  })

  test.each(cases)('%s', (_name, { input, overview, periods }) => {
    expect(computeStatsOverview(input)).toEqual(overview)
    for (const { period, expected } of periods) {
      expect(computePeriodStats(input, period)).toEqual(expected)
    }
  })

  // All time covers every live recording, so its total must equal the whole-catalog one.
  test.each(cases)(
    '%s: All time records what the old stats page did',
    (_name, { input, periods }) => {
      for (const { period, expected } of periods) {
        if (period.kind !== 'all_time') continue
        const { recorded, equivalence } = computeStats(input)
        expect({ recorded, equivalence }).toEqual({
          recorded: expected.recorded,
          equivalence: expected.equivalence,
        })
      }
    },
  )
})
