import { useMemo, useRef } from 'react'
import { isInstrument } from '../../db/types'
import { CATALOG_HEADER, hasPlayTiles, STATS_TITLE } from './copy'
import { periodKey } from './period'
import { useStatsScreen } from './useStatsScreen'
import { destination } from '../../layout/destinations'
import { useDestination } from '../../layout/useDestination'
import { usePaneTitleLine } from '../../layout/ColumnTitle'
import { BackLink, PaneBar } from '../../layout/PaneBar'
import { useFixedNow } from '../../ui/useNow'
import { Breakdowns } from './blocks/Breakdown'
import { Catalog } from './blocks/Catalog'
import { OverTime } from './blocks/OverTime'
import { PeriodHeader } from './blocks/PeriodHeader'
import { StatTiles } from './blocks/StatTiles'
import { Activity } from './blocks/Activity'
import { Highlights } from './blocks/Highlights'
import { WhenYouPlay } from './blocks/WhenYouPlay'
import { MostPlayed } from './blocks/MostPlayed'
import { HowYouPlay } from './blocks/HowYouPlay'
import { PlayedWith } from './blocks/PlayedWith'
import { Places } from './blocks/Places'

const SETTINGS = destination('settings')

/**
 * A look back over the catalog, as a document page. Every section follows the chosen year or
 * All time, except Catalog and the breakdowns, which describe today's catalog. A card shows only
 * when the period holds something for it; Catalog always shows. A value that is a catalog filter
 * opens the catalog's root with only that filter set.
 */
export function StatsPage({ now }: { now?: Date }) {
  const { root } = useDestination()
  const fixedNow = useFixedNow()
  const {
    view,
    overview,
    period,
    shown,
    stepYear,
    toggleAllTime,
    measure,
    selectMeasure,
    selectedDate,
    selectDate,
    selectBusiestDay,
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

  const instruments = view?.input.instruments
  const played = useMemo(() => new Set(instruments?.filter(isInstrument)), [instruments])

  return (
    <>
      <PaneBar
        title={STATS_TITLE}
        leading={<BackLink to={SETTINGS.root} label={SETTINGS.label} />}
      />
      <article className="max-w-page-wide @container mx-auto w-full px-4 pt-2 pb-12">
        <h1 ref={titleRef} className="t-page-title pb-6 select-text">
          {STATS_TITLE}
        </h1>
        {view && overview && shown && (
          <div className="flex flex-col gap-4 pb-8">
            <PeriodHeader
              period={period}
              overview={overview}
              totals={shown.periodStats.totals}
              today={view.today}
              onStepYear={stepYear}
              onToggleAllTime={toggleAllTime}
            />
            <StatTiles
              stats={shown.periodStats}
              overview={overview}
              today={view.today}
              measure={measure}
              onSelectMeasure={selectMeasure}
            />
            <OverTime
              stats={shown.periodStats}
              overview={overview}
              today={view.today}
              measure={measure}
              onSelectMeasure={selectMeasure}
            />
            {shown.periodStats.highlights.length > 0 && (
              <Highlights
                highlights={shown.periodStats.highlights}
                sources={{
                  input: view.input,
                  today: view.today,
                  tunesById: view.tunesById,
                  recordingTitles: view.recordingTitles,
                  played,
                }}
                onSelectBusiestDay={selectBusiestDay}
              />
            )}
            <div className="@stats-columns:grid-cols-2 grid gap-4">
              {shown.periodStats.activity.visible && (
                <Activity
                  activity={shown.periodStats.activity}
                  allTime={period.kind === 'all_time'}
                  today={view.today}
                  selectedDate={selectedDate}
                  onSelectDate={selectDate}
                />
              )}
              {shown.periodStats.hours && shown.periodStats.busiest_time && (
                <WhenYouPlay
                  key={periodKey(period)}
                  hours={shown.periodStats.hours}
                  busiest={shown.periodStats.busiest_time}
                />
              )}
              {(shown.playStats.most_played_by_plays.length > 0 ||
                shown.periodStats.most_played.length > 0) && (
                <MostPlayed
                  byPlays={shown.playStats.most_played_by_plays}
                  byTime={shown.periodStats.most_played}
                  tunesById={view.tunesById}
                  period={period}
                />
              )}
              {hasPlayTiles(shown.playStats) && (
                <HowYouPlay play={shown.playStats} tunesById={view.tunesById} period={period} />
              )}
              <Catalog
                counts={view.stats.counts}
                onStatus={(status) => filter({ status }, CATALOG_HEADER)}
                error={filterError(CATALOG_HEADER)}
              />
              <Breakdowns
                breakdowns={view.stats.breakdowns}
                played={played}
                onFilter={filter}
                filterError={filterError}
              />
              {shown.periodStats.players.length > 0 && (
                <PlayedWith players={shown.periodStats.players} />
              )}
              {shown.periodStats.places.length > 0 && (
                <Places period={period} places={shown.periodStats.places} />
              )}
            </div>
          </div>
        )}
      </article>
    </>
  )
}
