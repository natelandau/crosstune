import { act, renderHook } from '@testing-library/react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { getMeta, setMeta } from '../../db/meta'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { dataProviders } from '../../test/providers'
import { playEventRow, recordingRow, tuneRow, userTuneRow } from '../../test/rows'
import { DEFAULT_FILTERS, FACET_LABELS, META_CATALOG_FILTERS } from '../catalog/filters'
import { FILTER_SAVE_ERROR } from '../catalog/useCatalogFilters'
import { readSearchQuery, writeSearchQuery } from '../../ui/searchSession'
import type { Highlight } from './types'
import { useStatsScreen } from './useStatsScreen'

const NOW = new Date('2026-10-04T12:00:00.000Z')

let db: CrosstuneDb

beforeEach(() => {
  sessionStorage.clear()
  db = openTestDb()
})

function setup() {
  const openCatalog = vi.fn()
  const view = renderHook(() => useStatsScreen({ openCatalog, now: NOW }), {
    wrapper: dataProviders({ db }),
  })
  return { ...view, openCatalog }
}

describe('useStatsScreen', () => {
  it('filters the catalog by the one value alone and clears the query', async () => {
    await setMeta(db, META_CATALOG_FILTERS, { ...DEFAULT_FILTERS, key: 'D', genre: 'Irish' })
    writeSearchQuery('catalog', 'reel')
    const { result, openCatalog } = setup()
    await expect.poll(() => result.current.view).toBeDefined()
    await act(() => result.current.filterCatalog({ status: 'learning' }, FACET_LABELS.key))
    expect(await getMeta(db, META_CATALOG_FILTERS, null)).toEqual({
      ...DEFAULT_FILTERS,
      status: 'learning',
    })
    expect(readSearchQuery('catalog')).toBe('')
    expect(openCatalog).toHaveBeenCalledOnce()
  })

  it('reports a failed write under the group that made it and stays put', async () => {
    vi.spyOn(console, 'warn').mockImplementation(() => {})
    writeSearchQuery('catalog', 'reel')
    const { result, openCatalog } = setup()
    await expect.poll(() => result.current.view).toBeDefined()
    db.close()
    await act(() => result.current.filterCatalog({ genre: 'Irish' }, FACET_LABELS.genre))
    await expect.poll(() => result.current.filterError(FACET_LABELS.genre)).toBe(FILTER_SAVE_ERROR)
    expect(result.current.filterError(FACET_LABELS.composer)).toBeNull()
    expect(readSearchQuery('catalog')).toBe('reel')
    expect(openCatalog).not.toHaveBeenCalled()
  })

  it('reports a later failure only under the header that made it', async () => {
    vi.spyOn(console, 'warn').mockImplementation(() => {})
    const { result } = setup()
    await expect.poll(() => result.current.view).toBeDefined()
    db.close()
    await act(() => result.current.filterCatalog({ genre: 'Irish' }, FACET_LABELS.genre))
    await expect.poll(() => result.current.filterError(FACET_LABELS.genre)).toBe(FILTER_SAVE_ERROR)
    await act(() => result.current.filterCatalog({ composer: 'Ed Haley' }, FACET_LABELS.composer))
    await expect
      .poll(() => result.current.filterError(FACET_LABELS.composer))
      .toBe(FILTER_SAVE_ERROR)
    expect(result.current.filterError(FACET_LABELS.genre)).toBeNull()
  })
})

async function addTuneCreatedAt(id: string, createdAt: string) {
  await db.tunes.put(tuneRow(id, `Tune ${id}`))
  await db.user_tunes.put(userTuneRow(`u-${id}`, id, { created_at: createdAt }))
}

/** Seeds data in 2024 and 2026 only, so 2025 is not a period. */
async function seedYears() {
  await addTuneCreatedAt('t1', '2024-05-10T12:00:00.000Z')
  await addTuneCreatedAt('t2', '2026-02-10T12:00:00.000Z')
}

const yearOf = (period: { kind: string; year?: number }) =>
  period.kind === 'year' ? period.year : period.kind

describe('useStatsScreen period', () => {
  it('opens on the current year and computes it', async () => {
    await seedYears()
    const { result } = setup()
    expect(result.current.period).toEqual({ kind: 'year', year: 2026 })
    await expect
      .poll(() => result.current.periodStats?.period)
      .toEqual({ kind: 'year', year: 2026 })
    await expect.poll(() => result.current.overview?.years).toEqual([2024, 2026])
  })

  it('steps between the years with data, and not past the last one', async () => {
    await seedYears()
    const { result } = setup()
    await expect.poll(() => result.current.overview).toBeDefined()
    act(() => result.current.stepYear(1))
    await expect.poll(() => yearOf(result.current.period)).toBe(2026)
    act(() => result.current.selectDate('2026-02-10'))
    act(() => result.current.stepYear(-1))
    await expect.poll(() => yearOf(result.current.period)).toBe(2024)
    await expect.poll(() => result.current.selectedDate).toBeNull()
    act(() => result.current.stepYear(-1))
    await expect.poll(() => yearOf(result.current.period)).toBe(2024)
    await expect.poll(() => result.current.periodStats?.totals.tunes_added).toBe(1)
  })

  it('returns to the year shown before when All time is toggled twice', async () => {
    await seedYears()
    const { result } = setup()
    await expect.poll(() => result.current.overview).toBeDefined()
    act(() => result.current.stepYear(-1))
    await expect.poll(() => yearOf(result.current.period)).toBe(2024)
    act(() => result.current.toggleAllTime())
    await expect.poll(() => yearOf(result.current.period)).toBe('all_time')
    await expect.poll(() => result.current.periodStats?.totals.tunes_added).toBe(2)
    act(() => result.current.toggleAllTime())
    await expect.poll(() => yearOf(result.current.period)).toBe(2024)
  })

  it('switches All time to the busiest day’s year when that day is selected', async () => {
    await seedYears()
    await db.recordings.put(
      recordingRow('r1', { added_at: '2026-03-14T12:00:00.000Z', duration_ms: 600_000 }),
    )
    const { result } = setup()
    await expect.poll(() => result.current.overview).toBeDefined()
    act(() => result.current.stepYear(-1))
    act(() => result.current.toggleAllTime())
    await expect.poll(() => yearOf(result.current.period)).toBe('all_time')
    const busiest = () =>
      result.current.periodStats?.highlights.find(
        (highlight): highlight is Extract<Highlight, { kind: 'busiest_day' }> =>
          highlight.kind === 'busiest_day',
      )
    await expect.poll(() => busiest()?.date).toBe('2026-03-14')
    act(() => result.current.selectBusiestDay(busiest()!.date))
    await expect.poll(() => yearOf(result.current.period)).toBe(2026)
    await expect.poll(() => result.current.selectedDate).toBe('2026-03-14')
  })

  it('in All time, switches to a selected date’s year only outside the activity range', async () => {
    await seedYears()
    const { result } = setup()
    await expect.poll(() => result.current.overview).toBeDefined()
    act(() => result.current.toggleAllTime())
    await expect.poll(() => result.current.periodStats?.period.kind).toBe('all_time')
    act(() => result.current.selectDate('2026-02-10'))
    await expect.poll(() => result.current.selectedDate).toBe('2026-02-10')
    await expect.poll(() => yearOf(result.current.period)).toBe('all_time')
    act(() => result.current.selectDate('2024-05-10'))
    await expect.poll(() => yearOf(result.current.period)).toBe(2024)
    await expect.poll(() => result.current.selectedDate).toBe('2024-05-10')
  })

  it('recomputes a period already shown when the rows change', async () => {
    await seedYears()
    const { result } = setup()
    await expect.poll(() => result.current.periodStats?.recorded.count).toBe(0)
    act(() => result.current.stepYear(-1))
    await expect.poll(() => yearOf(result.current.periodStats!.period)).toBe(2024)
    await db.recordings.put(recordingRow('r1', { added_at: '2026-03-14T12:00:00.000Z' }))
    act(() => result.current.stepYear(1))
    await expect.poll(() => result.current.periodStats?.recorded.count).toBe(1)
  })

  it.each([
    { delta: -1 as const, nearest: 2022 },
    { delta: 1 as const, nearest: 2026 },
  ])(
    'steps $delta from a shown year that lost its data to the nearest year with data',
    async ({ delta, nearest }) => {
      await seedYears()
      await addTuneCreatedAt('t0', '2022-05-10T12:00:00.000Z')
      const { result } = setup()
      await expect.poll(() => result.current.overview?.years).toEqual([2022, 2024, 2026])
      act(() => result.current.stepYear(-1))
      await expect.poll(() => yearOf(result.current.period)).toBe(2024)
      await db.user_tunes.delete('u-t1')
      await expect.poll(() => result.current.overview?.years).toEqual([2022, 2026])
      act(() => result.current.stepYear(delta))
      await expect.poll(() => yearOf(result.current.period)).toBe(nearest)
    },
  )

  it('shows Tunes added once Tunes learned is selected and no tune is learned any more', async () => {
    await db.tunes.put(tuneRow('t1', 'Tune t1'))
    await db.user_tunes.put(userTuneRow('u-t1', 't1', { learned_on: '2026-04-01' }))
    const { result } = setup()
    await expect.poll(() => result.current.overview?.uses_learning).toBe(true)
    act(() => result.current.selectMeasure('tunes_learned'))
    await expect.poll(() => result.current.measure).toBe('tunes_learned')
    await db.user_tunes.put(userTuneRow('u-t1', 't1', { learned_on: null }))
    await expect.poll(() => result.current.overview?.uses_learning).toBe(false)
    await expect.poll(() => result.current.measure).toBe('tunes_added')
  })

  it('in All time, makes a busiest day selectable only in a year that shows Activity', async () => {
    await db.recordings.put(recordingRow('r1', { added_at: '2024-03-14T12:00:00.000Z' }))
    for (let day = 14; day < 21; day++) {
      await db.play_events.put(
        playEventRow(`p${day}`, { started_at: `2026-03-${day}T12:00:00.000Z` }),
      )
    }
    const { result } = setup()
    await expect.poll(() => result.current.overview).toBeDefined()
    act(() => result.current.toggleAllTime())
    await expect.poll(() => result.current.periodStats?.period.kind).toBe('all_time')
    expect(result.current.isBusiestDaySelectable('2024-03-14')).toBe(false)
    expect(result.current.isBusiestDaySelectable('2026-03-14')).toBe(true)
  })
})
