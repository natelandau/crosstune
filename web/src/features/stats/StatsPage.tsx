import { useRef } from 'react'
import { CATALOG_HEADER, STATS_TITLE } from './copy'
import { useStatsScreen } from './useStatsScreen'
import { destination } from '../../layout/destinations'
import { useDestination } from '../../layout/useDestination'
import { usePaneTitleLine } from '../../layout/ColumnTitle'
import { BackLink, PaneBar } from '../../layout/PaneBar'
import { useFixedNow } from '../../ui/useNow'
import { Breakdowns } from './blocks/Breakdown'
import { Counts } from './blocks/Counts'
import { Heatmap } from './blocks/Heatmap'
import { OverTime } from './blocks/OverTime'
import { PeriodHeader } from './blocks/PeriodHeader'
import { StatTiles } from './blocks/StatTiles'
import { OnThisDay } from './blocks/OnThisDay'
import { Rarities } from './blocks/Rarities'
import { Recorded } from './blocks/Recorded'

const SETTINGS = destination('settings')

/**
 * A look back over the catalog, as a document page. The period header, the stat tiles, and Over
 * time follow the chosen year or All time. Counts and the recorded total always show; every
 * other block shows only when the catalog holds something for it. A value that is a catalog
 * filter opens the catalog's root with only that filter set.
 */
export function StatsPage({ now }: { now?: Date }) {
  const { root } = useDestination()
  const fixedNow = useFixedNow()
  const {
    view,
    overview,
    period,
    periodStats,
    stepYear,
    toggleAllTime,
    measure,
    selectMeasure,
    filterCatalog,
    filterError,
  } = useStatsScreen({
    openCatalog: () => root('catalog'),
    now: now ?? fixedNow,
  })
  const titleRef = useRef<HTMLHeadingElement>(null)
  usePaneTitleLine(titleRef)
  const filter = (patch: Parameters<typeof filterCatalog>[0], header: string) => {
    void filterCatalog(patch, header)
  }

  return (
    <>
      <PaneBar
        title={STATS_TITLE}
        leading={<BackLink to={SETTINGS.root} label={SETTINGS.label} />}
      />
      <article className="max-w-page @container mx-auto w-full px-4 pt-2 pb-12">
        <h1 ref={titleRef} className="t-page-title pb-6 select-text">
          {STATS_TITLE}
        </h1>
        {view && overview && periodStats && (
          <div className="flex flex-col gap-4 pb-8">
            <PeriodHeader
              period={period}
              overview={overview}
              totals={periodStats.totals}
              today={view.today}
              onStepYear={stepYear}
              onToggleAllTime={toggleAllTime}
            />
            <StatTiles
              stats={periodStats}
              overview={overview}
              today={view.today}
              measure={measure}
              onSelectMeasure={selectMeasure}
            />
            <OverTime
              key={period.kind === 'all_time' ? period.kind : period.year}
              stats={periodStats}
              overview={overview}
              today={view.today}
              measure={measure}
              onSelectMeasure={selectMeasure}
            />
          </div>
        )}
        {view && (
          <>
            <Counts
              counts={view.stats.counts}
              onStatus={(status) => filter({ status }, CATALOG_HEADER)}
              error={filterError(CATALOG_HEADER)}
            />
            <Recorded
              recorded={view.stats.recorded}
              equivalence={view.stats.equivalence}
              tuneTitles={view.tuneTitles}
            />
            {view.stats.heatmap.visible && (
              <Heatmap heatmap={view.stats.heatmap} today={view.today} />
            )}
            {view.stats.on_this_day.length > 0 && (
              <OnThisDay
                lines={view.stats.on_this_day}
                tuneTitles={view.tuneTitles}
                recordingTitles={view.recordingTitles}
              />
            )}
            <Breakdowns
              breakdowns={view.stats.breakdowns}
              onFilter={filter}
              filterError={filterError}
            />
            {view.stats.rarities.length > 0 && (
              <Rarities rarities={view.stats.rarities} tuneTitles={view.tuneTitles} />
            )}
          </>
        )}
      </article>
    </>
  )
}
