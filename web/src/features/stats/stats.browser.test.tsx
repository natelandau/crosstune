import { expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { SETTINGS_STATS_PATH, statsTunePath } from '../settings/settingsPaths'
import { STATUS_LABELS } from '../../constants'
import type { Instrument } from '../../api/vocabulary'
import { setInstruments } from '../../commands/settings'
import { getMeta, setMeta } from '../../db/meta'
import type { CrosstuneDb } from '../../db/schema'
import { SEARCH_TUNES } from '../catalog/catalogCopy'
import { NO_INSTRUMENTS } from '../settings/useInstruments'
import { DEFAULT_FILTERS, FACET_LABELS, facetLabel, META_CATALOG_FILTERS } from '../catalog/filters'
import { PREVIOUS_YEAR } from '../../ui/partialDate'
import { readSearchQuery, writeSearchQuery } from '../../ui/searchSession'
import {
  ACTIVITY_HEADER,
  activityDayDetail,
  catalogCountsLine,
  countKeys,
  countTimes,
  formatTimePlaying,
  HIGHLIGHT_LABELS,
  HOW_YOU_PLAY_HEADER,
  keysHeadline,
  loopName,
  mostLoopedDetail,
  PLAY_TILE_LABELS,
  playsInARow,
  speedChange,
  speedRange,
  KEYS_HEADER,
  MOST_PLAYED_HEADER,
  MOST_PLAYED_LINE,
  MOST_PLAYED_PLAYS,
  MOST_PLAYED_PLAYS_LINE,
  MOST_PLAYED_TIME,
  countPlays,
  PLACES_HEADER,
  placesHeadline,
  PLAYED_WITH_HEADER,
  playedWithHeadline,
  rankedRowLabel,
  recordingsMadePart,
  SHOW_ALL,
  SHOW_LESS,
  SUMMARY_SEPARATOR,
  TODAY,
  tunesAddedPart,
  HIGHLIGHTS_HEADER,
  hourCellDetail,
  monthLabel,
  UNNAMED_PLACE,
  WHEN_YOU_PLAY_HEADER,
  ALL_TIME,
  CATALOG_HEADER,
  CURRENT_YEAR_RANGE,
  MEASURE_LABELS,
  measureLine,
  measureUnitLine,
  measureValue,
  MONTHS_HEADER,
  NOT_RECORDED_VALUE,
  notRecordedBefore,
  overTimeChartLabel,
  PAST_YEAR_RANGE,
  periodScope,
  selectedBarLine,
  seriesScope,
  sinceLabel,
  summaryLead,
  summarySentence,
  untrackedBarLabel,
  LEARNING_LABEL,
  rarityLine,
  STATS_TITLE,
  summaryLine,
  TUNES_LABEL,
  valueLabel,
} from './copy'
import { countRecordings } from '../../text/format'
import { shownMeasures } from './measures'
import type { ActivityDay } from './types'
import { openTestDb } from '../../test/db'
import {
  loopRow,
  playEventRow,
  practiceSessionRow,
  scanRow,
  recordingRow,
  tuneRow,
  userTuneRow,
} from '../../test/rows'
import { destination } from '../../layout/destinations'
import { SIDEBAR } from '../../app/Sidebar'
import { TUNE } from '../tune/tunePageCopy'
import { recordingPage } from '../../test/practice'
import { renderApp } from '../../test/renderApp'
import { fakeMapKit } from '../../test/fakeMapKit'
import type { MapKit } from '../../platform/mapkit'
import { MapKitContext } from '../../platform/useMapKit'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { SETTINGS_CATEGORIES } from '../settings/settingsCopy'
import { FixedNow } from '../../ui/useNow'
import { MAP_UNAVAILABLE } from '../../ui/LocationMap'
import { holdMotionClock, motionFrames } from '../../test/motionClock'
import { emulateReducedMotion } from '../../test/reducedMotion'
import { pollStill } from '../../test/stillPoll'
import { backgroundUnder, contrastRatio, glyphColor } from '../../test/contrast'
import { stubSystemDarkForTest } from '../../test/scheme'

vi.mock('@clerk/react', () => import('../../fixture/clerkStub'))

const PHONE = { width: 390, height: 844 }
const WIDE = { width: 1280, height: 800 }
const SETTINGS = destination('settings')
const CATALOG = destination('catalog')

const at = (router: { state: { location: { pathname: string } } }) => () =>
  router.state.location.pathname

async function addTune(
  db: CrosstuneDb,
  id: string,
  title: string,
  tune: Parameters<typeof tuneRow>[2] = {},
  status = 'known',
) {
  await db.tunes.put(tuneRow(id, title, tune))
  await db.user_tunes.put(userTuneRow(`u-${id}`, id, { status }))
}

async function mount(
  path: string,
  frame = PHONE,
  seed?: (db: CrosstuneDb) => Promise<unknown>,
  mapkit?: MapKit,
) {
  const db = openTestDb()
  await seed?.(db)
  const analytics = recordingAnalytics()
  const app = await renderApp({
    path,
    db,
    frame,
    wrap: (app) => (
      <AnalyticsProvider client={analytics}>
        <MapKitContext.Provider value={async () => mapkit ?? null}>
          <FixedNow value={NOW.getTime()}>{app}</FixedNow>
        </MapKitContext.Provider>
      </AnalyticsProvider>
    ),
  })
  return { ...app, db, analytics }
}

/** The day the stats page opens on, so the current year and its comparisons never drift. */
const NOW = new Date('2026-10-04T12:00:00.000Z')
const NOW_DATE = '2026-10-04'

/** Adds a known tune added on `createdAt`, an instant. */
async function addTuneOn(db: CrosstuneDb, id: string, createdAt: string, learnedOn?: string) {
  await db.tunes.put(tuneRow(id, `Tune ${id}`))
  await db.user_tunes.put(
    userTuneRow(`u-${id}`, id, { created_at: createdAt, learned_on: learnedOn ?? null }),
  )
}

const catalog = () => page.getByRole('region', { name: CATALOG_HEADER })

it('shows the tune total and a legend row per status with its count', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await addTune(db, 't1', 'Sally Ann', {}, 'known')
    await addTune(db, 't2', 'Cluck Old Hen', {}, 'known')
    await addTune(db, 't3', 'Angeline the Baker', {}, 'learning')
    await addTune(db, 't4', 'Bonaparte’s Retreat', {}, 'want_to_learn')
    await db.scans.put(scanRow('s1', 't1'))
  })
  await expect.element(page.getByRole('heading', { level: 1, name: STATS_TITLE })).toBeVisible()
  await expect.element(catalog().getByText(TODAY, { exact: true })).toBeVisible()
  await expect.poll(() => catalog().query()?.textContent).toMatch(new RegExp(`4\\s*${TUNES_LABEL}`))
  for (const [status, n] of [
    ['known', 2],
    ['learning', 1],
    ['want_to_learn', 1],
  ] as const) {
    await expect
      .element(catalog().getByRole('button', { name: valueLabel(STATUS_LABELS[status], n) }))
      .toBeVisible()
  }
  const counts = { lists: 0, links: 0, scans: 1, scan_tunes: 1, archived: 0 }
  await expect
    .element(catalog().getByText(catalogCountsLine(counts), { exact: true }))
    .toBeVisible()
})

it('shows a breakdown’s top 6, expands it in place with Show all, and collapses it with Show less', async () => {
  const genres = Array.from({ length: 8 }, (_, i) => `Genre ${String.fromCharCode(65 + i)}`)
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    for (const [i, genre] of genres.entries()) await addTune(db, `t${i}`, `Tune ${i}`, { genre })
  })
  const block = page.getByRole('region', { name: FACET_LABELS.genre })
  const rows = block.getByRole('button', { name: /^Genre / })
  await expect.element(rows).toHaveLength(6)
  await block.getByRole('button', { name: SHOW_ALL, exact: true }).click()
  await expect.element(rows).toHaveLength(8)
  const showLess = block.getByRole('button', { name: SHOW_LESS, exact: true })
  await expect.element(showLess).toHaveFocus()
  await showLess.click()
  await expect.element(rows).toHaveLength(6)
})

it('keeps a tuning breakdown expanded when a second banjo renames it', async () => {
  const facet = 'tuning:five_string_banjo'
  const { db } = await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await setInstruments(db, 'user_1', ['five_string_banjo'])
    for (let i = 0; i < 8; i++) {
      await addTune(db, `t${i}`, `Tune ${i}`, {
        tunings: { five_string_banjo: { tuning: `Tuning ${i}` } },
      })
    }
  })
  const block = (played: Instrument[]) =>
    page.getByRole('region', { name: facetLabel(facet, new Set(played)), exact: true })
  await block(['five_string_banjo']).getByRole('button', { name: SHOW_ALL, exact: true }).click()
  await setInstruments(db, 'user_1', ['five_string_banjo', 'tenor_banjo'])
  await expect
    .element(
      block(['five_string_banjo', 'tenor_banjo']).getByRole('button', {
        name: SHOW_LESS,
        exact: true,
      }),
    )
    .toBeVisible()
})

it('shows each breakdown the catalog uses, the composer included', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    const major = ['major']
    await addTune(db, 't1', 'Sally Ann', {
      composer_names: ['Tommy Jarrell'],
      key: 'D',
      modes: major,
    })
    await addTune(db, 't2', 'Cluck Old Hen', {
      composer_names: ['Tommy Jarrell'],
      key: 'A',
      modes: major,
    })
    await addTune(db, 't3', 'Angeline the Baker', { key: 'D', modes: major })
  })
  const composer = page.getByRole('region', { name: FACET_LABELS.composer })
  await expect
    .element(composer.getByRole('button', { name: valueLabel('Tommy Jarrell', 2) }))
    .toBeVisible()
  const keys = page.getByRole('region', { name: KEYS_HEADER })
  await expect.element(keys.getByText(keysHeadline('D'), { exact: true })).toBeVisible()
  await expect
    .element(page.getByRole('region', { name: FACET_LABELS.genre }))
    .not.toBeInTheDocument()
})

it('opens the catalog with only the status chosen, the query cleared, and the sidebar agreeing', async () => {
  writeSearchQuery('catalog', 'reel')
  const { router, db } = await mount(SETTINGS_STATS_PATH, WIDE, async (db) => {
    await setMeta(db, META_CATALOG_FILTERS, {
      ...DEFAULT_FILTERS,
      status: 'known',
      genre: 'Irish',
      archived: true,
    })
    await addTune(db, 't1', 'Sally Ann', { genre: 'Irish' }, 'known')
    await addTune(db, 't2', 'Angeline the Baker', {}, 'learning')
  })
  await catalog()
    .getByRole('button', { name: valueLabel(LEARNING_LABEL, 1) })
    .click()
  await expect.poll(at(router)).toBe(CATALOG.root)
  await expect
    .element(
      page
        .getByRole('navigation', { name: SIDEBAR })
        .getByRole('button', { name: LEARNING_LABEL, exact: true }),
    )
    .toHaveAttribute('aria-current', 'page')
  await expect.element(page.getByRole('searchbox', { name: SEARCH_TUNES })).toHaveValue('')
  await expect
    .poll(() => getMeta(db, META_CATALOG_FILTERS, null))
    .toEqual({ ...DEFAULT_FILTERS, status: 'learning' })
  expect(readSearchQuery('catalog')).toBe('')
})

it('filters the catalog by key and mode from a row in Keys', async () => {
  const { router, db } = await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await setMeta(db, META_CATALOG_FILTERS, { ...DEFAULT_FILTERS, genre: 'Irish' })
    await addTune(db, 't1', 'Sally Ann', { key: 'D', modes: ['major'] })
    await addTune(db, 't2', 'Red Haired Boy', { key: 'D', modes: ['mixolydian'] })
  })
  await page
    .getByRole('region', { name: KEYS_HEADER })
    .getByRole('button', { name: valueLabel('D mixolydian', 1) })
    .click()
  await expect.poll(at(router)).toBe(CATALOG.root)
  await expect
    .poll(() => getMeta(db, META_CATALOG_FILTERS, null))
    .toEqual({ ...DEFAULT_FILTERS, key: 'D', mode: 'mixolydian' })
})

it('opens the longest recording with the stats as its source', async () => {
  const { router, analytics } = await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await addTune(db, 't1', 'Sally Ann')
    await db.recordings.put(
      recordingRow('r1', {
        tune_id: 't1',
        added_at: '2026-03-14T18:00:00.000Z',
        duration_ms: 3 * 60_000,
      }),
    )
  })
  await page
    .getByRole('button', { name: new RegExp(`^${HIGHLIGHT_LABELS.longest_recording} `) })
    .click()
  await expect.element(recordingPage()).toBeVisible()
  await expect.poll(at(router)).toBe(`${statsTunePath('t1')}/recordings/r1`)
  await expect
    .poll(() =>
      analytics
        .sends()
        .filter((send) => send.name === 'recording_page_opened')
        .map((send) => send.props),
    )
    .toEqual([expect.objectContaining({ recording_id: 'r1', source: 'stats' })])
})

it('opens a most played tune from its row', async () => {
  const { router } = await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await addTune(db, 't1', 'Sally Ann', { key: 'D' })
    await db.play_events.put(
      playEventRow('p1', {
        started_at: '2026-03-14T12:00:00.000Z',
        listened_ms: 12 * 60_000,
        tune_id: 't1',
      }),
    )
  })
  await mostPlayed()
    .getByRole('link', { name: rankedRowLabel('Sally Ann', countPlays(1)) })
    .click()
  await expect.poll(at(router)).toBe(statsTunePath('t1'))
})

const mostPlayed = () => page.getByRole('region', { name: MOST_PLAYED_HEADER })
const mostPlayedRanking = (name: string) => mostPlayed().getByRole('radio', { name, exact: true })
const mostPlayedRows = () =>
  mostPlayed()
    .getByRole('link')
    .elements()
    .map((row) => row.getAttribute('aria-label'))

it('ranks Most played by plays, switches to Time, and opens a new period on Plays', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await addTune(db, 't1', 'Sally Ann')
    await addTune(db, 't2', 'Cluck Old Hen')
    const play = (id: string, tune_id: string, started_at: string, minutes: number) =>
      db.play_events.put(playEventRow(id, { tune_id, started_at, listened_ms: minutes * 60_000 }))
    await play('p1', 't1', '2026-03-14T12:00:00.000Z', 2)
    await play('p2', 't1', '2026-03-15T12:00:00.000Z', 2)
    await play('p3', 't1', '2026-03-16T12:00:00.000Z', 2)
    await play('p4', 't2', '2026-03-17T12:00:00.000Z', 20)
    await play('p5', 't1', '2025-03-14T12:00:00.000Z', 2)
  })
  await expect.element(mostPlayedRanking(MOST_PLAYED_PLAYS)).toBeChecked()
  await expect
    .element(mostPlayed().getByText(MOST_PLAYED_PLAYS_LINE, { exact: true }))
    .toBeVisible()
  await expect
    .poll(mostPlayedRows)
    .toEqual([
      rankedRowLabel('Sally Ann', countPlays(3)),
      rankedRowLabel('Cluck Old Hen', countPlays(1)),
    ])

  // The switch is one tab stop, reached with Tab, whose choice follows the arrow keys.
  const plays = mostPlayedRanking(MOST_PLAYED_PLAYS).element() as HTMLElement
  const tabStops = [
    ...document.querySelectorAll<HTMLElement>('a[href], button, [tabindex]'),
  ].filter((element) => element.tabIndex >= 0 && element.checkVisibility())
  tabStops[tabStops.indexOf(plays) - 1]?.focus()
  await userEvent.keyboard('{Tab}')
  await expect.element(mostPlayedRanking(MOST_PLAYED_PLAYS)).toHaveFocus()
  await userEvent.keyboard('{ArrowRight}')
  await expect.element(mostPlayedRanking(MOST_PLAYED_TIME)).toBeChecked()
  await expect.element(mostPlayed().getByText(MOST_PLAYED_LINE, { exact: true })).toBeVisible()
  await expect
    .poll(mostPlayedRows)
    .toEqual([
      rankedRowLabel('Cluck Old Hen', formatTimePlaying(20 * 60_000)),
      rankedRowLabel('Sally Ann', formatTimePlaying(6 * 60_000)),
    ])

  await page.getByRole('button', { name: PREVIOUS_YEAR }).click()
  await expect.element(mostPlayedRanking(MOST_PLAYED_PLAYS)).toBeChecked()
  await expect.poll(mostPlayedRows).toEqual([rankedRowLabel('Sally Ann', countPlays(1))])
})

it.each([
  {
    only: 'Time, when every play was skipped',
    play: { recording_id: 'rec-1', skipped: true },
    line: MOST_PLAYED_LINE,
    value: formatTimePlaying(4 * 60_000),
  },
  {
    only: 'Plays, when every play was of a link',
    play: { recording_id: null, link_id: 'l1', timed: false, service: 'youtube' as const },
    line: MOST_PLAYED_PLAYS_LINE,
    value: countPlays(1),
  },
])('shows Most played by $only alone, with no switch', async ({ play, line, value }) => {
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await addTune(db, 't1', 'Sally Ann')
    await db.play_events.put(
      playEventRow('p1', {
        tune_id: 't1',
        started_at: '2026-03-14T12:00:00.000Z',
        listened_ms: 4 * 60_000,
        ...play,
      }),
    )
  })
  await expect.element(mostPlayed().getByText(line, { exact: true })).toBeVisible()
  await expect.poll(mostPlayedRows).toEqual([rankedRowLabel('Sally Ann', value)])
  await expect.element(mostPlayed().getByRole('radiogroup')).not.toBeInTheDocument()
})

/** Recordings added in the current year, two at a named place and one known only by its spot. */
async function seedPlaces(db: CrosstuneDb) {
  const at = { place_lat: 36.66, place_lon: -80.92 }
  await db.recordings.put(
    recordingRow('r1', { added_at: '2026-03-14T18:00:00.000Z', place_name: 'Fries', ...at }),
  )
  await db.recordings.put(
    recordingRow('r2', { added_at: '2026-04-14T18:00:00.000Z', place_name: 'Fries', ...at }),
  )
  await db.recordings.put(
    recordingRow('r3', { added_at: '2026-05-14T18:00:00.000Z', place_lat: 37.1, place_lon: -81.2 }),
  )
}

it('shows a selected pin’s name and count under the map', async () => {
  const { mapkit, seen } = fakeMapKit()
  await mount(SETTINGS_STATS_PATH, PHONE, seedPlaces, mapkit)
  const places = page.getByRole('region', { name: PLACES_HEADER })
  await expect.element(places.getByText(placesHeadline(2), { exact: true })).toBeVisible()
  const pin = places.getByRole('button', { name: rankedRowLabel('Fries', countRecordings(2)) })
  await pin.click()
  const fries = ['Fries', countRecordings(2)].join(SUMMARY_SEPARATOR)
  await expect.element(places.getByRole('status')).toHaveTextContent(fries)
  await places
    .getByRole('button', { name: rankedRowLabel(UNNAMED_PLACE, countRecordings(1)) })
    .click()
  await expect
    .element(places.getByRole('status'))
    .toHaveTextContent([UNNAMED_PLACE, countRecordings(1)].join(SUMMARY_SEPARATOR))
  // The map fits every pin.
  await expect.poll(() => seen.shownItems.at(-1)).toHaveLength(2)
})

/** Fries in the current year and the year before, so a pin shows in both periods. */
async function seedPlacesTwoYears(db: CrosstuneDb) {
  const at = { place_lat: 36.66, place_lon: -80.92, place_name: 'Fries' }
  await db.recordings.put(recordingRow('r1', { added_at: '2026-03-14T18:00:00.000Z', ...at }))
  await db.recordings.put(recordingRow('r2', { added_at: '2025-03-14T18:00:00.000Z', ...at }))
}

it('clears a selected pin when the period changes', async () => {
  const { mapkit } = fakeMapKit()
  await mount(SETTINGS_STATS_PATH, PHONE, seedPlacesTwoYears, mapkit)
  const places = page.getByRole('region', { name: PLACES_HEADER })
  const fries = places.getByRole('button', { name: rankedRowLabel('Fries', countRecordings(1)) })
  await fries.click()
  await expect.element(fries).toHaveAttribute('aria-pressed', 'true')
  await page.getByRole('button', { name: PREVIOUS_YEAR }).click()
  await expect.element(fries).toHaveAttribute('aria-pressed', 'false')
  await expect.element(places.getByRole('status')).toHaveTextContent('')
})

it('tries the map again in a new period after it failed', async () => {
  const options = { mapFails: true }
  const { mapkit, seen } = fakeMapKit(options)
  await mount(SETTINGS_STATS_PATH, PHONE, seedPlacesTwoYears, mapkit)
  const places = page.getByRole('region', { name: PLACES_HEADER })
  const fries = places.getByRole('button', { name: rankedRowLabel('Fries', countRecordings(1)) })
  await expect.element(places.getByText(MAP_UNAVAILABLE, { exact: true })).toBeVisible()
  options.mapFails = false
  await page.getByRole('button', { name: PREVIOUS_YEAR }).click()
  await expect.element(fries).toBeVisible()
  await expect.poll(() => seen.maps).toHaveLength(1)
})

it('shows Played with from the names on the period’s recordings', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await db.recordings.put(
      recordingRow('r1', {
        added_at: '2026-03-14T18:00:00.000Z',
        player_names: ['Ruth Adams', 'Ben'],
      }),
    )
    await db.recordings.put(
      recordingRow('r2', { added_at: '2026-04-14T18:00:00.000Z', player_names: ['Ruth Adams'] }),
    )
  })
  const playedWith = page.getByRole('region', { name: PLAYED_WITH_HEADER })
  await expect
    .element(playedWith.getByText(playedWithHeadline('Ruth Adams'), { exact: true }))
    .toBeVisible()
  await expect.element(playedWith.getByText(countRecordings(2), { exact: true })).toBeVisible()
})

it('counts only recordings made in Crosstune, never an uploaded or imported one', async () => {
  const player_names = ['Ruth Adams']
  const added_at = '2026-03-14T18:00:00.000Z'
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await db.recordings.put(recordingRow('r1', { added_at, player_names }))
    await db.recordings.put(recordingRow('r2', { added_at, player_names, source: 'upload' }))
    await db.recordings.put(
      recordingRow('r3', {
        added_at,
        player_names,
        source: 'import',
        origin: 'slippery_hill',
        origin_url: 'https://www.slippery-hill.com/x',
      }),
    )
  })
  const playedWith = page.getByRole('region', { name: PLAYED_WITH_HEADER })
  await expect.element(playedWith.getByText(countRecordings(1), { exact: true })).toBeVisible()
})

it('leaves out Played with and Places with no players or places', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, (db) =>
    db.recordings.put(recordingRow('r1', { added_at: '2026-03-14T18:00:00.000Z' })),
  )
  await expect.element(catalog()).toBeVisible()
  await expect
    .element(page.getByRole('region', { name: PLAYED_WITH_HEADER }))
    .not.toBeInTheDocument()
  await expect.element(page.getByRole('region', { name: PLACES_HEADER })).not.toBeInTheDocument()
})

it('sits in the detail beside the settings on wide, and the stats block leaves a tune as Back', async () => {
  const { router } = await mount(SETTINGS.root, WIDE, async (db) => {
    for (const [i, key] of ['A', 'B', 'C'].entries())
      await addTune(db, `t${i}`, `Tune ${key}`, { key, modes: ['major'] })
  })
  const settings = page.getByRole('region', { name: SETTINGS.label })
  // The block's name goes on to say the split bar's counts.
  const block = settings.getByRole('link', {
    name: new RegExp(`^${summaryLine({ tunes: 3, lists: 0, recordings: 0, scans: 0, ms: 0 })}`),
  })
  await block.click()
  await expect.poll(at(router)).toBe(SETTINGS_STATS_PATH)
  await expect.element(settings.getByRole('grid', { name: SETTINGS_CATEGORIES })).toBeVisible()
  const detail = page.getByRole('main', { name: STATS_TITLE })
  await expect.element(detail.getByRole('heading', { level: 1, name: STATS_TITLE })).toBeVisible()
  // Wide shows the settings beside the page, so it has no Back.
  await expect.element(detail.getByRole('link', { name: SETTINGS.label })).not.toBeInTheDocument()
  const line = rarityLine(
    { attribute: 'key_mode', value: 'B major', tune_id: 't1' },
    NO_INSTRUMENTS,
  )
  await detail.getByRole('link', { name: new RegExp(`^${line}`) }).click()
  await expect.poll(at(router)).toBe(statsTunePath('t1'))
  await expect
    .element(
      page.getByRole('main', { name: TUNE }).getByRole('heading', { level: 1, name: 'Tune B' }),
    )
    .toBeVisible()
  await expect.element(settings.getByRole('grid', { name: SETTINGS_CATEGORIES })).toBeVisible()
  await expect.element(block).toHaveAttribute('aria-current', 'page')

  await block.click()
  await expect.poll(at(router)).toBe(SETTINGS_STATS_PATH)
  expect(router.state.historyAction).toBe('POP')
  await expect.element(detail.getByRole('heading', { level: 1, name: STATS_TITLE })).toBeVisible()
  await router.navigate(-1)
  await expect.poll(at(router)).toBe(SETTINGS.root)
})

it('shows by itself on the phone with Back to Settings', async () => {
  const { router } = await mount(SETTINGS_STATS_PATH)
  const back = page.getByRole('main').getByRole('link', { name: SETTINGS.label })
  await expect.element(page.getByRole('heading', { level: 1, name: STATS_TITLE })).toBeVisible()
  await back.click()
  await expect.poll(at(router)).toBe(SETTINGS.root)
})

const overTime = () => page.getByRole('region', { name: MONTHS_HEADER })
const tile = (label: string) => page.getByRole('button', { name: new RegExp(`^${label} `) })
const chip = (label: string) => overTime().getByRole('button', { name: label, exact: true })
const bar = (name: string) => overTime().getByRole('button', { name })

it('selects a tile’s measure in Over time, and a new measure starts with no bar selected', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, (db) => addTuneOn(db, 't1', '2026-03-15T12:00:00.000Z'))
  await expect.element(chip(MEASURE_LABELS.tunes_added)).toHaveAttribute('aria-pressed', 'true')
  const march = () => bar(measureLine('tunes_added', 1, seriesScope('2026-03')))
  await march().click()
  await expect.element(march()).toHaveAttribute('aria-pressed', 'true')
  await tile(MEASURE_LABELS.recordings).click()
  await expect.element(chip(MEASURE_LABELS.recordings)).toHaveAttribute('aria-pressed', 'true')
  await expect.element(tile(MEASURE_LABELS.recordings)).toHaveAttribute('aria-pressed', 'true')
  await expect.element(chip(MEASURE_LABELS.tunes_added)).toHaveAttribute('aria-pressed', 'false')
  await chip(MEASURE_LABELS.tunes_added).click()
  await expect.element(march()).toHaveAttribute('aria-pressed', 'false')
})

async function seedSevenAdded(db: CrosstuneDb) {
  for (let i = 0; i < 7; i++) await addTuneOn(db, `t${i}`, '2026-03-15T12:00:00.000Z')
}

const addedTile = () =>
  tile(MEASURE_LABELS.tunes_added).getByText(measureValue('tunes_added', 7), { exact: true })

it('counts a tile up from zero while its name already reads the final value', async () => {
  holdMotionClock()
  await mount(SETTINGS_STATS_PATH, PHONE, seedSevenAdded)
  const zero = tile(MEASURE_LABELS.tunes_added).getByText('0', { exact: true })
  await expect.element(zero).toBeVisible()
  await expect
    .element(page.getByRole('button', { name: new RegExp(`^${MEASURE_LABELS.tunes_added} 7 `) }))
    .toBeVisible()
  await pollStill(() => {
    motionFrames(100)
    return zero.query() === null && addedTile().query() !== null
  }).toBe(true)
})

it('shows a tile’s final value on the first paint with reduced motion', async () => {
  await emulateReducedMotion()
  holdMotionClock()
  await mount(SETTINGS_STATS_PATH, PHONE, seedSevenAdded)
  await expect.element(addedTile()).toBeVisible()
  await expect
    .element(tile(MEASURE_LABELS.tunes_added).getByText('0', { exact: true }))
    .not.toBeInTheDocument()
})

it('clears a selected bar when the period changes', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await addTuneOn(db, 't1', '2026-03-15T12:00:00.000Z')
    await addTuneOn(db, 't2', '2025-03-15T12:00:00.000Z')
  })
  const march = (month: string) => bar(measureLine('tunes_added', 1, seriesScope(month)))
  await march('2026-03').click()
  await expect.element(march('2026-03')).toHaveAttribute('aria-pressed', 'true')
  await page.getByRole('button', { name: PREVIOUS_YEAR }).click()
  await expect.element(march('2025-03')).toHaveAttribute('aria-pressed', 'false')
  await expect.element(overTime().getByRole('status')).toHaveTextContent('')
})

it('draws a visible focus ring on a tile and a chip that are not selected', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, (db) => addTuneOn(db, 't1', '2026-03-15T12:00:00.000Z'))
  for (const control of [tile(MEASURE_LABELS.recordings), chip(MEASURE_LABELS.recordings)]) {
    await expect.element(control).toBeVisible()
    // A key press first, so the browser treats the focus as keyboard focus and shows the ring.
    await userEvent.keyboard('{Tab}')
    control.element().focus()
    await expect.element(control).toHaveFocus()
    const style = getComputedStyle(control.element())
    expect(style.outlineStyle).not.toBe('none')
    expect(style.outlineColor).not.toBe('rgba(0, 0, 0, 0)')
  }
})

it('shows a selected month against the same month a year before, and clears it on a second press', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    for (let i = 0; i < 7; i++) await addTuneOn(db, `now${i}`, '2026-03-15T12:00:00.000Z')
    for (let i = 0; i < 4; i++) await addTuneOn(db, `before${i}`, '2025-03-15T12:00:00.000Z')
  })
  const announced = overTime().getByRole('status')
  const totalLine = overTime().getByText(
    measureUnitLine('tunes_added', 7, periodScope({ kind: 'year', year: 2026 }, null, '')),
    { exact: true },
  )
  const selectedLine = selectedBarLine(
    'tunes_added',
    7,
    seriesScope('2026-03'),
    4,
    seriesScope('2025-03'),
  )
  await expect.element(totalLine).toBeVisible()
  const march = bar(measureLine('tunes_added', 7, seriesScope('2026-03')))
  // A hover shows the month but announces nothing; only a press does.
  await march.hover()
  await expect.element(overTime().getByText(selectedLine, { exact: true })).toBeVisible()
  await expect.element(announced).toHaveTextContent('')
  await march.click()
  await expect
    .element(announced)
    .toHaveTextContent(`${measureValue('tunes_added', 7)} ${selectedLine}`)
  await expect.element(march).toHaveAttribute('aria-pressed', 'true')
  await march.click()
  await expect.element(march).toHaveAttribute('aria-pressed', 'false')
  await expect.element(announced).toHaveTextContent('')
  await expect.element(totalLine).toBeVisible()
})

it('reaches the Over time bars in one tab stop and walks the months with the arrow keys', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, (db) => addTuneOn(db, 't1', '2026-03-15T12:00:00.000Z'))
  const lastChip = chip(MEASURE_LABELS.time_playing)
  await expect.element(lastChip).toBeVisible()
  lastChip.element().focus()
  await userEvent.keyboard('{Tab}')
  await expect.element(bar(measureLine('tunes_added', 0, seriesScope('2026-01')))).toHaveFocus()
  await userEvent.keyboard('{ArrowRight}')
  await expect.element(bar(measureLine('tunes_added', 0, seriesScope('2026-02')))).toHaveFocus()
  await userEvent.keyboard('{Tab}')
  const bars = overTime().getByRole('group', {
    name: overTimeChartLabel('tunes_added', periodScope({ kind: 'year', year: 2026 }, null, '')),
  })
  await expect.poll(() => bars.element().contains(document.activeElement)).toBe(false)
})

it.each([
  { usesLearning: false, learned: null },
  { usesLearning: true, learned: 1 },
])(
  'shows Tunes learned only to a musician who uses learning: $usesLearning',
  async ({ usesLearning, learned }) => {
    await mount(SETTINGS_STATS_PATH, PHONE, (db) =>
      addTuneOn(db, 't1', '2026-03-15T12:00:00.000Z', usesLearning ? '2026-04-01' : undefined),
    )
    const sentence = summarySentence({
      lead: summaryLead({ kind: 'year', year: 2026 }, '2026-03', '2026-10-04'),
      added: 1,
      learned,
      recordings: 0,
    })
    await expect.element(page.getByText(sentence, { exact: true })).toBeVisible()
    await expect.element(tile(MEASURE_LABELS.tunes_added)).toBeVisible()
    if (usesLearning) {
      await expect.element(tile(MEASURE_LABELS.tunes_learned)).toBeVisible()
      await expect.element(chip(MEASURE_LABELS.tunes_learned)).toBeVisible()
    } else {
      await expect.element(tile(MEASURE_LABELS.tunes_learned)).not.toBeInTheDocument()
      await expect.element(chip(MEASURE_LABELS.tunes_learned)).not.toBeInTheDocument()
    }
  },
)

it('shows a dash for time playing in a year before tracking started', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await addTuneOn(db, 't1', '2025-05-10T12:00:00.000Z')
    await db.play_events.put(playEventRow('p1', { started_at: '2026-10-01T12:00:00.000Z' }))
  })
  await page.getByRole('button', { name: PREVIOUS_YEAR }).click()
  await expect
    .element(
      page.getByRole('button', {
        name: `${MEASURE_LABELS.time_playing} ${NOT_RECORDED_VALUE} ${notRecordedBefore('2026-10-01')}`,
      }),
    )
    .toBeVisible()
  // A month before tracking reads as not recorded, never as 0.
  await chip(MEASURE_LABELS.time_playing).click()
  await bar(untrackedBarLabel('2025-03', '2026-10-01')).click()
  await expect
    .element(overTime().getByRole('status'))
    .toHaveTextContent(`${NOT_RECORDED_VALUE} ${notRecordedBefore('2026-10-01')}`)
})

it('labels the period above the year: the current year, a past year, and All time', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await addTuneOn(db, 't1', '2024-08-20T12:00:00.000Z')
    await addTuneOn(db, 't2', '2025-05-10T12:00:00.000Z')
  })
  await expect.element(page.getByText(CURRENT_YEAR_RANGE, { exact: true })).toBeVisible()
  await page.getByRole('button', { name: PREVIOUS_YEAR }).click()
  await expect.element(page.getByText(PAST_YEAR_RANGE, { exact: true })).toBeVisible()
  await page.getByRole('button', { name: ALL_TIME, exact: true }).click()
  // The tiles' notes repeat the date in All time; the header's label comes first.
  await expect.element(page.getByText(sinceLabel('2024-08'), { exact: true }).first()).toBeVisible()
})

const MINUTE = 60_000
const highlights = () => page.getByRole('region', { name: HIGHLIGHTS_HEADER })
const activity = () => page.getByRole('region', { name: ACTIVITY_HEADER })
const whenYouPlay = () => page.getByRole('region', { name: WHEN_YOU_PLAY_HEADER })

/** The busiest day of the seeded week: 42 minutes playing, one recording made, two tunes added. */
const BUSIEST: ActivityDay = {
  date: '2026-03-14',
  playing_ms: 42 * MINUTE,
  recordings: 1,
  tunes_added: 2,
  status_changes: 0,
  scan_views: 0,
  weight_ms: 43 * MINUTE,
  level: 4,
}
const BUSIEST_PLAY = '2026-03-14T12:00:00.000Z'

/** Seven days with music, Mar 14 to 20, so Activity and When you play both show. */
async function seedWeek(db: CrosstuneDb) {
  await db.play_events.put(
    playEventRow('p0', { started_at: BUSIEST_PLAY, listened_ms: 42 * MINUTE }),
  )
  for (let i = 1; i < 7; i++) {
    const started = `2026-03-${14 + i}T12:00:00.000Z`
    await db.play_events.put(
      playEventRow(`p${i}`, { started_at: started, listened_ms: 5 * MINUTE }),
    )
  }
  await db.recordings.put(
    recordingRow('rec-1', { added_at: '2026-03-14T18:00:00.000Z', duration_ms: MINUTE }),
  )
  await addTuneOn(db, 'a', '2026-03-14T12:00:00.000Z')
  await addTuneOn(db, 'b', '2026-03-14T12:00:00.000Z')
}

it.each([
  { frame: PHONE, calendars: true },
  { frame: WIDE, calendars: false },
])(
  'shows Activity as month calendars on a phone and as one year grid on wide: $calendars',
  async ({ frame, calendars }) => {
    await mount(SETTINGS_STATS_PATH, frame, seedWeek)
    const day = activity().getByRole('img', { name: activityDayDetail(BUSIEST, NOW_DATE) })
    await expect.element(day).toBeVisible()
    const march = activity().getByRole('group', { name: monthLabel('2026-03'), exact: true })
    if (calendars) await expect.element(march.getByRole('img').first()).toBeVisible()
    else await expect.element(march).not.toBeInTheDocument()
  },
)

it('shows a selected day’s date and parts in Activity', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, seedWeek)
  const detail = activityDayDetail(BUSIEST, NOW_DATE)
  await expect.element(activity().getByRole('status')).toHaveTextContent('')
  await activity().getByRole('img', { name: detail }).click()
  await expect.element(activity().getByRole('status')).toHaveTextContent(detail)
})

it.each([
  { frame: PHONE, key: 'ArrowDown' },
  { frame: WIDE, key: 'ArrowRight' },
])('moves a week in Activity with $key in each layout', async ({ frame, key }) => {
  await mount(SETTINGS_STATS_PATH, frame, seedWeek)
  await activity()
    .getByRole('img', { name: activityDayDetail(BUSIEST, NOW_DATE) })
    .click()
  const grid = activity().getByRole('group', { name: ACTIVITY_HEADER, exact: true })
  grid.element().focus()
  await expect.element(grid).toHaveFocus()
  await userEvent.keyboard(`{${key}}`)
  const weekLater = activityDayDetail(
    { ...BUSIEST, date: '2026-03-21', playing_ms: 0, recordings: 0, tunes_added: 0, level: 0 },
    NOW_DATE,
  )
  await expect.element(activity().getByRole('status')).toHaveTextContent(weekLater)
})

it('selects the busiest day in Activity from its highlight', async () => {
  await mount(SETTINGS_STATS_PATH, WIDE, seedWeek)
  await highlights()
    .getByRole('button', { name: new RegExp(`^${HIGHLIGHT_LABELS.busiest_day} `) })
    .click()
  await expect
    .element(activity().getByRole('status'))
    .toHaveTextContent(activityDayDetail(BUSIEST, NOW_DATE))
})

it('reads a busiest day with no time playing as what else happened on it', async () => {
  // In All time, a day older than the last 12 months is outside Activity's range.
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await db.recordings.put(
      recordingRow('rec-1', { added_at: '2024-03-14T18:00:00.000Z', duration_ms: MINUTE }),
    )
    await addTuneOn(db, 'a', '2024-03-14T12:00:00.000Z')
    await addTuneOn(db, 'b', '2024-03-14T12:00:00.000Z')
  })
  await page.getByRole('button', { name: ALL_TIME, exact: true }).click()
  const detail = [recordingsMadePart(1), tunesAddedPart(2)].join(SUMMARY_SEPARATOR)
  await expect.element(highlights().getByText(detail, { exact: true })).toBeVisible()
})

it.each([
  ['light', false],
  ['dark', true],
])(
  'draws every data-color glyph at 3:1 on its tint in %s, a hovered card included',
  async (_name, dark) => {
    stubSystemDarkForTest(dark)
    await mount(SETTINGS_STATS_PATH, WIDE, async (db) => {
      await seedWeek(db)
      await addTuneOn(db, 'learned', '2026-03-14T12:00:00.000Z', '2026-03-20')
    })
    await expect.poll(() => document.documentElement.dataset.scheme).toBe(dark ? 'dark' : 'light')
    await expect.element(tile(MEASURE_LABELS.tunes_learned)).toBeVisible()
    await expect.element(highlights()).toBeVisible()
    const glyphs = [
      ...shownMeasures(true).map((measure) => tile(MEASURE_LABELS[measure]).element()),
      overTime().element(),
    ].map((holder) => holder.querySelector('svg')!)
    for (const glyph of glyphs) {
      expect(contrastRatio(glyphColor(glyph), backgroundUnder(glyph))).toBeGreaterThanOrEqual(3)
    }
    for (const card of highlights().element().querySelectorAll('li > *')) {
      await userEvent.hover(card)
      // The card eases into its hover, so measure once the transition has run.
      await expect.poll(() => card.getAnimations().length).toBe(0)
      const glyph = card.querySelector('svg')!
      expect(contrastRatio(glyphColor(glyph), backgroundUnder(glyph))).toBeGreaterThanOrEqual(3)
    }
  },
)

it('shows the time in a When you play cell', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, seedWeek)
  // The page reads instants in the device's zone, as the browser's own clock does.
  const local = new Date(BUSIEST_PLAY)
  const cell = hourCellDetail((local.getDay() + 6) % 7, local.getHours(), 42 * MINUTE)
  await whenYouPlay().getByRole('img', { name: cell }).click()
  await expect.element(whenYouPlay().getByRole('status')).toHaveTextContent(cell)
})

it('leaves out Activity and When you play under seven days with music', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, (db) =>
    db.play_events.put(playEventRow('p1', { started_at: BUSIEST_PLAY })),
  )
  await expect.element(highlights()).toBeVisible()
  await expect.element(whenYouPlay()).not.toBeInTheDocument()
  await expect.element(activity()).not.toBeInTheDocument()
  // With no Activity card to show the day, the Busiest day card selects nothing.
  await expect
    .element(highlights().getByText(HIGHLIGHT_LABELS.busiest_day, { exact: true }))
    .toBeVisible()
  await expect.element(highlights().getByRole('button')).not.toBeInTheDocument()
})

it('leaves out every optional card on an empty account, and shows no NaN', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE)
  await expect.element(page.getByText(CURRENT_YEAR_RANGE, { exact: true })).toBeVisible()
  for (const header of [
    HIGHLIGHTS_HEADER,
    ACTIVITY_HEADER,
    WHEN_YOU_PLAY_HEADER,
    MOST_PLAYED_HEADER,
    PLAYED_WITH_HEADER,
    PLACES_HEADER,
    HOW_YOU_PLAY_HEADER,
  ]) {
    await expect.element(page.getByRole('region', { name: header })).not.toBeInTheDocument()
  }
  await expect.element(page.getByText('NaN')).not.toBeInTheDocument()
})

/**
 * A year of play in March: a run of three plays of Sally Ann, Cluck Old Hen raised from 60% to
 * full speed, and twelve minutes on Sally Ann's loop B part.
 */
async function seedPlaying(db: CrosstuneDb) {
  await addTune(db, 't1', 'Sally Ann', { key: 'D' })
  await addTune(db, 't2', 'Cluck Old Hen', { key: 'G' })
  await db.recordings.put(recordingRow('rec-1', { tune_id: 't1' }))
  await db.recordings.put(recordingRow('rec-2', { tune_id: 't2' }))
  await db.recording_loops.put(loopRow({ id: 'loop-1', recording_id: 'rec-1', label: 'B part' }))
  for (const [i, repeated] of [false, true, true].entries()) {
    await db.play_events.put(
      playEventRow(`run${i}`, {
        tune_id: 't1',
        recording_id: 'rec-1',
        started_at: `2026-03-14T12:0${i}:00.000Z`,
        repeated,
      }),
    )
  }
  await db.practice_sessions.put(
    practiceSessionRow('slow', {
      tune_id: 't2',
      recording_id: 'rec-2',
      started_at: '2026-03-15T12:00:00.000Z',
      speed_percent: 60,
    }),
  )
  await db.play_events.put(
    playEventRow('full', {
      tune_id: 't2',
      recording_id: 'rec-2',
      started_at: '2026-03-16T12:00:00.000Z',
    }),
  )
  await db.practice_sessions.put(
    practiceSessionRow('looped', {
      tune_id: 't1',
      recording_id: 'rec-1',
      started_at: '2026-03-17T12:00:00.000Z',
      duration_ms: 12 * MINUTE,
      loop_ids: ['loop-1'],
    }),
  )
}

const howYouPlay = () => page.getByRole('region', { name: HOW_YOU_PLAY_HEADER })
const playTile = (label: string) =>
  howYouPlay().getByRole('button', { name: new RegExp(`^${label} `) })

it('shows On repeat, Biggest speed gain, and Most looped, and opens each one’s tune', async () => {
  const { router } = await mount(SETTINGS_STATS_PATH, PHONE, seedPlaying)
  const cards = [
    [HIGHLIGHT_LABELS.on_repeat, 'Sally Ann', playsInARow(3), 't1'],
    [HIGHLIGHT_LABELS.speed_gain, 'Cluck Old Hen', speedChange(60, 100), 't2'],
    [HIGHLIGHT_LABELS.most_looped, 'B part', mostLoopedDetail('Sally Ann', 12 * MINUTE), 't1'],
  ] as const
  for (const [label, value, detail, tuneId] of cards) {
    await highlights()
      .getByRole('link', { name: [label, value, detail].join(' '), exact: true })
      .click()
    await expect.poll(at(router)).toBe(statsTunePath(tuneId))
    await router.navigate(SETTINGS_STATS_PATH)
    await expect.element(highlights()).toBeVisible()
  }
})

it('shows a Most looped loop whose recording has no tune, and opens nothing from it', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await db.recordings.put(recordingRow('rec-1'))
    await db.recording_loops.put(loopRow({ id: 'loop-1', start_ms: 32_000, end_ms: 48_000 }))
    await db.practice_sessions.put(
      practiceSessionRow('looped', {
        started_at: '2026-03-17T12:00:00.000Z',
        duration_ms: 11 * MINUTE,
        loop_ids: ['loop-1'],
      }),
    )
  })
  await expect
    .element(highlights().getByText(loopName(null, 32_000, 48_000), { exact: true }))
    .toBeVisible()
  await expect
    .element(
      highlights().getByRole('link', { name: new RegExp(`^${HIGHLIGHT_LABELS.most_looped} `) }),
    )
    .not.toBeInTheDocument()
  await expect
    .element(
      highlights().getByRole('button', { name: new RegExp(`^${HIGHLIGHT_LABELS.most_looped} `) }),
    )
    .not.toBeInTheDocument()
})

it('opens one How you play list at a time from its tile, and closes it from the same tile', async () => {
  const { router } = await mount(SETTINGS_STATS_PATH, PHONE, seedPlaying)
  const speed = playTile(PLAY_TILE_LABELS.speed)
  const loops = playTile(PLAY_TILE_LABELS.loops)
  const speedRow = howYouPlay().getByRole('link', {
    name: rankedRowLabel('Cluck Old Hen', speedChange(60, 100)),
  })
  const loopRowName = rankedRowLabel(
    `B part${SUMMARY_SEPARATOR}Sally Ann`,
    formatTimePlaying(12 * MINUTE),
  )
  await expect.element(speed).toHaveAttribute('aria-pressed', 'false')
  await expect.element(howYouPlay().getByRole('link')).not.toBeInTheDocument()

  await speed.click()
  await expect.element(speed).toHaveAttribute('aria-pressed', 'true')
  await expect.element(speedRow).toBeVisible()
  await expect.element(howYouPlay().getByText(speedRange(60, 100), { exact: true })).toBeVisible()

  await loops.click()
  await expect.element(speed).toHaveAttribute('aria-pressed', 'false')
  await expect.element(loops).toHaveAttribute('aria-pressed', 'true')
  await expect.element(speedRow).not.toBeInTheDocument()
  await expect.element(howYouPlay().getByRole('link', { name: loopRowName })).toBeVisible()

  await loops.click()
  await expect.element(loops).toHaveAttribute('aria-pressed', 'false')
  await expect.element(howYouPlay().getByRole('link')).not.toBeInTheDocument()

  await speed.click()
  await speedRow.click()
  await expect.poll(at(router)).toBe(statsTunePath('t2'))
})

it('shows no tile or headline for a tool the musician never used', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await addTune(db, 't1', 'Sally Ann', { key: 'D' })
    await db.play_events.put(
      playEventRow('p1', { tune_id: 't1', started_at: '2026-03-14T12:00:00.000Z' }),
    )
  })
  await expect.element(playTile(PLAY_TILE_LABELS.keys)).toBeVisible()
  for (const label of [PLAY_TILE_LABELS.speed, PLAY_TILE_LABELS.loops, PLAY_TILE_LABELS.isolate]) {
    await expect.element(playTile(label)).not.toBeInTheDocument()
  }
  // With only Keys used, the headline names the key count, as the Keys tile's value does.
  await expect
    .poll(() => howYouPlay().getByText(countKeys(1), { exact: true }).elements().length)
    .toBe(2)
})

it('shows a How you play tile with no list to open as plain text', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await addTune(db, 't1', 'Sally Ann')
    await db.play_events.put(
      playEventRow('p1', {
        tune_id: 't1',
        started_at: '2026-03-14T12:00:00.000Z',
        context: 'list',
        skipped: true,
      }),
    )
  })
  await expect.element(howYouPlay().getByText(countTimes(1), { exact: true })).toBeVisible()
  const label = howYouPlay().getByText(PLAY_TILE_LABELS.skipped, { exact: true })
  await expect.element(label).toBeVisible()
  await expect.element(playTile(PLAY_TILE_LABELS.skipped)).not.toBeInTheDocument()
  await expect.element(howYouPlay().getByRole('button')).not.toBeInTheDocument()
  await label.click()
  // Only the tiles' own list: no ranked list opened under them.
  await expect.element(howYouPlay().getByRole('list')).toHaveLength(1)
})
