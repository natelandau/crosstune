import { expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { SETTINGS_STATS_PATH, statsTunePath } from '../settings/settingsPaths'
import { STATUS_LABELS } from '../../constants'
import { getMeta, setMeta } from '../../db/meta'
import type { CrosstuneDb } from '../../db/schema'
import { SEARCH_TUNES } from '../catalog/catalogCopy'
import { DEFAULT_FILTERS, FACET_LABELS, META_CATALOG_FILTERS } from '../catalog/filters'
import { readSearchQuery, writeSearchQuery } from '../../ui/searchSession'
import {
  ACTIVITY_HEADER,
  activityDayDetail,
  HIGHLIGHT_LABELS,
  recordingsMadePart,
  SUMMARY_SEPARATOR,
  tunesAddedPart,
  HIGHLIGHTS_HEADER,
  hourCellDetail,
  monthLabel,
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
  PAST_YEAR_RANGE,
  periodScope,
  PREVIOUS_YEAR,
  selectedBarLine,
  seriesScope,
  sinceLabel,
  summaryLead,
  summarySentence,
  untrackedBarLabel,
  dayDetail,
  keyCellLabel,
  keyModeCellLabel,
  LEARNING_LABEL,
  rarityLine,
  showAllLabel,
  STATS_TITLE,
  summaryLine,
  countsLine,
  TUNES_LABEL,
  valueLabel,
} from './copy'
import type { ActivityDay, Day, Heatmap as HeatmapData } from './types'
import { openTestDb } from '../../test/db'
import { playEventRow, recordingRow, tuneRow, userTuneRow } from '../../test/rows'
import { destination } from '../../layout/destinations'
import { SIDEBAR } from '../../app/Sidebar'
import { TUNE } from '../tune/tunePageCopy'
import { renderWithProviders } from '../../test/render'
import { renderApp } from '../../test/renderApp'
import { Heatmap } from './blocks/Heatmap'
import { SETTINGS_CATEGORIES } from '../settings/settingsCopy'
import { FixedNow } from '../../ui/useNow'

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

async function mount(path: string, frame = PHONE, seed?: (db: CrosstuneDb) => Promise<unknown>) {
  const db = openTestDb()
  await seed?.(db)
  const app = await renderApp({
    path,
    db,
    frame,
    wrap: (app) => <FixedNow value={NOW.getTime()}>{app}</FixedNow>,
  })
  return { ...app, db }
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

const counts = () => page.getByRole('region', { name: CATALOG_HEADER })

it('shows the tune total and the status split with each count', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await addTune(db, 't1', 'Sally Ann', {}, 'known')
    await addTune(db, 't2', 'Cluck Old Hen', {}, 'known')
    await addTune(db, 't3', 'Angeline the Baker', {}, 'learning')
    await addTune(db, 't4', 'Bonaparte’s Retreat', {}, 'want_to_learn')
  })
  await expect.element(page.getByRole('heading', { level: 1, name: STATS_TITLE })).toBeVisible()
  await expect.poll(() => counts().query()?.textContent).toMatch(new RegExp(`4\\s*${TUNES_LABEL}`))
  await expect
    .element(counts().getByRole('button', { name: valueLabel(STATUS_LABELS.known, 2) }))
    .toBeVisible()
  await expect
    .element(counts().getByRole('button', { name: valueLabel(STATUS_LABELS.learning, 1) }))
    .toBeVisible()
  await expect
    .element(counts().getByRole('button', { name: valueLabel(STATUS_LABELS.want_to_learn, 1) }))
    .toBeVisible()
  await expect
    .element(counts().getByText(countsLine({ lists: 0, links: 0, scans: 0, scan_tunes: 0 })))
    .toBeVisible()
})

it('shows a long breakdown’s top 8 and expands it in place to every value', async () => {
  const genres = Array.from({ length: 12 }, (_, i) => `Genre ${String.fromCharCode(65 + i)}`)
  await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    for (const [i, genre] of genres.entries()) await addTune(db, `t${i}`, `Tune ${i}`, { genre })
  })
  const block = page.getByRole('region', { name: FACET_LABELS.genre })
  const rows = () => block.getByRole('button', { name: /^Genre / }).elements().length
  await expect.poll(rows).toBe(8)
  const showAll = block.getByRole('button', { name: showAllLabel(12) })
  await showAll.click()
  await expect.poll(rows).toBe(12)
  await expect.element(showAll).not.toBeInTheDocument()
  // The first value it revealed takes focus, so the keyboard carries on where the button was.
  await expect.element(block.getByRole('button', { name: valueLabel(genres[8]!, 1) })).toHaveFocus()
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
  await counts()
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

it('filters the catalog by a key alone from its key cell, and by key and mode from a mode cell', async () => {
  const { router, db } = await mount(SETTINGS_STATS_PATH, PHONE, async (db) => {
    await setMeta(db, META_CATALOG_FILTERS, { ...DEFAULT_FILTERS, mode: 'minor' })
    await addTune(db, 't1', 'Sally Ann', { key: 'D', modes: ['major'] })
    await addTune(db, 't2', 'Red Haired Boy', { key: 'D', modes: ['mixolydian'] })
  })
  await page.getByRole('button', { name: keyCellLabel('D', 2) }).click()
  await expect.poll(at(router)).toBe(CATALOG.root)
  await expect
    .poll(() => getMeta(db, META_CATALOG_FILTERS, null))
    .toEqual({ ...DEFAULT_FILTERS, key: 'D' })

  await router.navigate(SETTINGS_STATS_PATH)
  await page.getByRole('button', { name: keyModeCellLabel('D', 'mixolydian', 1) }).click()
  await expect
    .poll(() => getMeta(db, META_CATALOG_FILTERS, null))
    .toEqual({ ...DEFAULT_FILTERS, key: 'D', mode: 'mixolydian' })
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
  const line = rarityLine({ attribute: 'key_mode', value: 'B major', tune_id: 't1' })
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

const blankDay = (date: string, level: Day['level'], recordings: number): Day => ({
  date,
  music_ms: 0,
  plays: 0,
  practice_sessions: 0,
  scan_views: 0,
  tunes_added: 0,
  recordings,
  status_changes: 0,
  level,
})

it('moves the heatmap’s detail line with the arrow keys, a week across and a day down', async () => {
  // Two weeks from a Sunday; every day recorded something, so each one has a detail.
  const days = Array.from({ length: 14 }, (_, i) => {
    const date = new Date(Date.UTC(2026, 8, 20 + i)).toISOString().slice(0, 10)
    return blankDay(date, ((i % 4) + 1) as Day['level'], i + 1)
  })
  const heatmap: HeatmapData = { visible: true, start: '2026-09-20', days }
  const today = '2026-10-03'
  renderWithProviders(<Heatmap heatmap={heatmap} today={today} />)
  const grid = page.getByRole('group', { name: ACTIVITY_HEADER })
  grid.element().focus()
  const detail = (day: Day) => page.getByText(dayDetail(day, today), { exact: true })
  await userEvent.keyboard('{End}')
  await expect.element(detail(days[13]!)).toBeVisible()
  await userEvent.keyboard('{ArrowLeft}')
  await expect.element(detail(days[6]!)).toBeVisible()
  await userEvent.keyboard('{ArrowUp}')
  await expect.element(detail(days[5]!)).toBeVisible()
  await userEvent.keyboard('{ArrowRight}')
  await expect.element(detail(days[12]!)).toBeVisible()
  await expect.element(grid).toHaveFocus()
})

const overTime = () => page.getByRole('region', { name: MONTHS_HEADER })
const tile = (label: string) => page.getByRole('button', { name: new RegExp(`^${label} `) })
const chip = (label: string) => overTime().getByRole('button', { name: label, exact: true })

it('selects a tile’s measure in Over time, and a new measure starts with no bar selected', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE, (db) => addTuneOn(db, 't1', '2026-03-15T12:00:00.000Z'))
  await expect.element(chip(MEASURE_LABELS.tunes_added)).toHaveAttribute('aria-pressed', 'true')
  const march = () =>
    overTime().getByRole('button', { name: measureLine('tunes_added', 1, seriesScope('2026-03')) })
  await march().click()
  await expect.element(march()).toHaveAttribute('aria-pressed', 'true')
  await tile(MEASURE_LABELS.recordings).click()
  await expect.element(chip(MEASURE_LABELS.recordings)).toHaveAttribute('aria-pressed', 'true')
  await expect.element(tile(MEASURE_LABELS.recordings)).toHaveAttribute('aria-pressed', 'true')
  await expect.element(chip(MEASURE_LABELS.tunes_added)).toHaveAttribute('aria-pressed', 'false')
  await chip(MEASURE_LABELS.tunes_added).click()
  await expect.element(march()).toHaveAttribute('aria-pressed', 'false')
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
  const march = overTime().getByRole('button', {
    name: measureLine('tunes_added', 7, seriesScope('2026-03')),
  })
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
  await overTime()
    .getByRole('button', { name: untrackedBarLabel('2025-03', '2026-10-01') })
    .click()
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

it('leaves out Highlights with nothing to highlight', async () => {
  await mount(SETTINGS_STATS_PATH, PHONE)
  await expect.element(page.getByText(CURRENT_YEAR_RANGE, { exact: true })).toBeVisible()
  await expect.element(highlights()).not.toBeInTheDocument()
})
