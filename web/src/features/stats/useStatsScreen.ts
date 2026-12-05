import { useDeferredValue, useMemo, useState } from 'react'
import { useDb } from '../../db/DbProvider'
import { DEFAULT_FILTERS, type CatalogFilters } from '../catalog/filters'
import { writeSearchQuery } from '../../ui/searchSession'
import { useCatalogFilters } from '../catalog/useCatalogFilters'
import { yearOf } from './calendar'
import { periodKey } from './period'
import { computePeriodStats, prepareStatsInput, type PreparedStatsInput } from './periodStats'
import { shownMeasures } from './measures'
import type { Measure, Period, PeriodStats, StatsOverview } from './types'
import { statsDayOf, useStats, type StatsView } from './useStats'

export interface StatsScreenOptions {
  openCatalog(): void
  /** The moment the page opened; the stats are for that day. */
  now?: Date
}

export interface StatsScreen {
  view: StatsView | undefined
  /** The years and boundaries every period shares; undefined until the rows have been read. */
  overview: StatsOverview | undefined
  period: Period
  /** The shown period's stats; undefined until the rows have been read. */
  periodStats: PeriodStats | undefined
  /** Steps to the next or previous year with data. Does nothing at either end or in All time. */
  stepYear(delta: -1 | 1): void
  /** Enters All time, or leaves it for the year shown before it. */
  toggleAllTime(): void
  /** The measure Over time shows. */
  measure: Measure
  selectMeasure(measure: Measure): void
  /** The day selected in Activity, `YYYY-MM-DD`, or null. */
  selectedDate: string | null
  /**
   * Selects a day, or clears the selection with null. In All time, a date outside the activity
   * range first switches the period to that date's year, so the day is on the grid.
   */
  selectDate(date: string | null): void
  /** Selects the Busiest day highlight's date. In All time it always switches to that year first. */
  selectBusiestDay(date: string): void
  /**
   * Opens the catalog showing exactly the tunes a value counted. When the filter cannot be
   * saved the catalog stays closed and `filterError(header)` reports it under `header`, the
   * group the value was tapped in. Never rejects.
   */
  filterCatalog(patch: Partial<CatalogFilters>, header: string): Promise<void>
  /** Why the last filter tapped under `header` could not be saved, or null. */
  filterError(header: string): string | null
}

/** The year a period shows, kept while All time is on so leaving it returns there. */
interface PeriodState {
  year: number
  allTime: boolean
}

/** The period's stats from the cache, computed and stored on the first ask. */
function periodStatsFor(
  cache: Map<string, PeriodStats>,
  prepared: PreparedStatsInput,
  period: Period,
): PeriodStats {
  const key = periodKey(period)
  const cached = cache.get(key)
  if (cached) return cached
  const computed = computePeriodStats(prepared, period)
  // Written during render: an idempotent lazy cache, the same input always gives the same result.
  cache.set(key, computed)
  return computed
}

/**
 * The nearest year with data before (`delta` -1) or after (`delta` 1) `year`, or undefined at
 * that end. `year` need not have data itself, such as a shown year whose rows were deleted, so
 * the arrows still lead back to a year that has. `years` is ascending.
 */
export function adjacentYear(
  years: readonly number[],
  year: number,
  delta: -1 | 1,
): number | undefined {
  return delta === 1 ? years.find((each) => each > year) : years.findLast((each) => each < year)
}

/** The stats page's data, its period and selections, and its catalog tap-through. */
export function useStatsScreen({ openCatalog, now }: StatsScreenOptions): StatsScreen {
  const db = useDb()
  // One day for the stats and the period, so the page opens on the year the stats count as today.
  const [day] = useState(() => statsDayOf(now ?? new Date()))
  const view = useStats(db, day)
  const [, updateFilters, error] = useCatalogFilters()
  // The header whose write failed, set only once it has, so a later tap elsewhere never carries
  // the message over before its own write settles. A write that succeeds clears the error.
  const [failed, setFailed] = useState<string | null>(null)
  const [periodState, setPeriodState] = useState<PeriodState>(() => ({
    year: yearOf(day.today),
    allTime: false,
  }))
  const [chosenMeasure, setMeasure] = useState<Measure>('tunes_added')
  const [selectedDate, setSelectedDate] = useState<string | null>(null)

  const input = view?.input
  // Read once per read of the rows; every period computes from it.
  const prepared = useMemo(() => input && prepareStatsInput(input), [input])
  const overview = prepared?.overview
  // One entry per period shown, so stepping back to a year does not compute it again. A new
  // input means the rows changed, which starts an empty cache.
  const periodCache = useMemo(
    () => (prepared ? new Map<string, PeriodStats>() : undefined),
    [prepared],
  )

  // The page shows the period a step behind the arrows while its stats compute, so stepping
  // through years never blocks a press. The steps themselves read the latest period.
  const shownPeriod = useDeferredValue(periodState)
  const period: Period = useMemo(
    () => (shownPeriod.allTime ? { kind: 'all_time' } : { kind: 'year', year: shownPeriod.year }),
    [shownPeriod],
  )
  const periodStats = prepared && periodCache && periodStatsFor(periodCache, prepared, period)
  // A measure the page no longer shows, such as Tunes learned once no tune is learned, falls back
  // to the first, so Over time never shows a measure with no chip.
  const measure =
    overview && !shownMeasures(overview.uses_learning).includes(chosenMeasure)
      ? 'tunes_added'
      : chosenMeasure

  const showYear = (year: number) => setPeriodState({ year, allTime: false })

  const stepYear = (delta: -1 | 1) => {
    if (!overview || periodState.allTime) return
    const next = adjacentYear(overview.years, periodState.year, delta)
    if (next === undefined) return
    showYear(next)
    setSelectedDate(null)
  }

  const toggleAllTime = () => {
    setPeriodState((state) => ({ ...state, allTime: !state.allTime }))
    setSelectedDate(null)
  }

  const selectDate = (date: string | null) => {
    const activity = periodStats?.activity
    const outsideActivity =
      date !== null && activity !== undefined && (date < activity.start || date > activity.end)
    if (periodState.allTime && outsideActivity) showYear(yearOf(date))
    setSelectedDate(date)
  }

  const selectBusiestDay = (date: string) => {
    if (periodState.allTime) showYear(yearOf(date))
    setSelectedDate(date)
  }

  // Every other filter and the search are cleared, so the catalog shows exactly the tunes the
  // value counted.
  const filterCatalog = async (patch: Partial<CatalogFilters>, header: string) => {
    try {
      await updateFilters({ ...DEFAULT_FILTERS, ...patch })
    } catch {
      setFailed(header)
      return
    }
    writeSearchQuery('catalog', '')
    openCatalog()
  }

  return {
    view,
    overview,
    period,
    periodStats,
    stepYear,
    toggleAllTime,
    measure,
    selectMeasure: setMeasure,
    selectedDate,
    selectDate,
    selectBusiestDay,
    filterCatalog,
    filterError: (header) => (failed === header ? error : null),
  }
}
