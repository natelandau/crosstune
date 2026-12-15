import { describe, expect, test } from 'vitest'
import { prepareStatsInput } from './periodStats'
import { computePlayStats } from './playStats'
import type { Period, PlayStats, StatsInput, StatsOverview } from './types'

interface Fixture {
  input: StatsInput
  overview: StatsOverview
  periods: { period: Period; expected: PlayStats }[]
}

// The Swift stats module reads the same files, so both clients agree to the byte.
const fixtures = import.meta.glob<Fixture>('../../../../fixtures/stats-play/*.json', {
  eager: true,
  import: 'default',
})

const cases = Object.entries(fixtures).map(
  ([path, fixture]) => [path.split('/').pop(), fixture] as const,
)

describe('computePlayStats', () => {
  test('finds the shared fixtures', () => {
    expect(cases.length).toBeGreaterThanOrEqual(11)
  })

  test.each(cases)('%s', (_name, { input, overview, periods }) => {
    const prepared = prepareStatsInput(input)
    expect(prepared.overview).toEqual(overview)
    for (const { period, expected } of periods) {
      expect(computePlayStats(prepared, period)).toEqual(expected)
    }
  })
})
