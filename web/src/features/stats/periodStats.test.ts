import { describe, expect, test } from 'vitest'
import { computePeriodStats, prepareStatsInput } from './periodStats'
import { computePlayStats } from './playStats'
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
    expect(cases.length).toBeGreaterThanOrEqual(31)
  })

  test.each(cases)('%s', (_name, { input, overview, periods }) => {
    const prepared = prepareStatsInput(input)
    expect(prepared.overview).toEqual(overview)
    for (const { period, expected } of periods) {
      const play = computePlayStats(prepared, period)
      expect(computePeriodStats(prepared, period, play)).toEqual(expected)
    }
  })
})
