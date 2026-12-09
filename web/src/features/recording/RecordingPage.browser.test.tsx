import { LOOPS_LABEL } from '../../ui/player/playerToolCopy'
import { act } from 'react'
import { expect, it, onTestFinished, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { deleteRecording } from '../../commands/recordings'
import type { CrosstuneDb } from '../../db/schema'
import { destination } from '../../layout/destinations'
import { recordingPath } from '../../layout/tuneHome'
import { openTestDb } from '../../test/db'
import { fakePlaybackEngine } from '../../test/providers'
import {
  entitlementRow,
  oldestRecordings,
  recordingFile,
  recordingRow,
  tuneRow,
  userTuneRow,
} from '../../test/rows'
import { renderApp } from '../../test/renderApp'
import { PHONE, WIDE } from '../../test/practice'
import { TAB_BAR } from '../../layout/tabs'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { NEXT_TUNE, PLAYER_REGION } from '../player/playerCopy'
import { CLOSE_PLAYER, OPEN_RECORDING, PAUSE, PLAY, REPEAT_LOOP } from '../player/transportCopy'
import { loopName } from '../../domain/loopModel'
import { WAVEFORM_LABEL } from '../practice/practiceCopy'
import { WAVEFORM_SLOT_PX } from '../practice/PracticeSurface'
import { DOWNLOAD, GO_TO_TUNE } from '../recordings/recordingNames'
import { SHARE } from '../recordings/export/exportCopy'
import {
  EXPORT_EVERYTHING,
  EXPORT_THIS_RECORDING,
  LAPSED_PREMIUM_TITLE,
  PREMIUM_RECORDINGS_TITLE,
  SUBSCRIBE,
  SUBSCRIBE_UNAVAILABLE_TITLE,
  SUBSCRIBED,
} from '../plan/planCopy'
import type { Store } from '../../billing/store'
import type { SyncEngine } from '../../sync/types'
import type { Density } from '../../platform/density'
import { fakeStore } from '../../test/fakeStore'
import { SPLIT } from '../practice/splitCopy'
import { DELETE } from '../../ui/confirmCopy'
import { DONT_PLAY_FIRST, PLAY_FIRST_IN_LISTS } from '../tune/playSourceText'
import { playName } from '../recordings/recordingNames'
import { TUNE } from '../tune/tunePageCopy'
import { liveLoops } from '../../test/recordings'
import { practice, press, waveform } from '../../test/practice'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { NEW_TUNE_PATH } from '../../layout/tuneHome'
import { TRIM } from '../practice/trimCopy'
import { START_HANDLE } from '../practice/TrimStrip'
import { CANCEL } from '../../ui/confirmCopy'
import { PRACTICE as PRACTICE_BUTTON } from '../tune/tuneActionsCopy'
import { DETAILS, LISTEN } from './recordingPageCopy'
import { entryOf } from './recordingPageState'
import { OFFLINE } from '../../sync/labels'
import { countRecordings, PLAYERS_LABEL } from '../recordings/recordingsCopy'

const TUNE_PATH = '/catalog/t1'
const RECORDINGS = destination('recordings')
const CATALOG = destination('catalog')
const FAST = 'Fast version'
const SLOW = 'Slow version'

/** A tune with two minute-long recordings this device holds. */
async function seed(db: CrosstuneDb) {
  await db.tunes.put(tuneRow('t1', 'Old Joe Clark'))
  await db.user_tunes.put(userTuneRow('u-t1', 't1'))
  for (const [id, label, position] of [
    ['rA', FAST, 0],
    ['rB', SLOW, 1],
  ] as const) {
    await db.recordings.put(
      recordingRow(id, {
        tune_id: 't1',
        label,
        position,
        duration_ms: 60_000,
        source_duration_ms: 60_000,
      }),
    )
    await db.recording_files.put(
      recordingFile(id, {
        blob: new Blob(['x'], { type: 'audio/mp4' }),
        local_duration_ms: 60_000,
      }),
    )
  }
}

async function mount(
  path: string,
  frame = PHONE,
  {
    lapsed = false,
    analytics = recordingAnalytics(),
    before,
    store,
    sync,
    density,
  }: {
    lapsed?: boolean
    density?: Density
    analytics?: ReturnType<typeof recordingAnalytics>
    store?: Store
    sync?: Partial<SyncEngine>
    /** Changes the seeded rows before the app renders. */
    before?: (db: CrosstuneDb) => Promise<unknown>
  } = {},
) {
  const db = openTestDb()
  await seed(db)
  await before?.(db)
  if (lapsed) {
    await db.recordings.bulkPut(oldestRecordings())
    await db.entitlements.put(
      entitlementRow({ premium_source: 'stripe', premium_expires_at: '2026-01-01T00:00:00.000Z' }),
    )
  }
  const engine = fakePlaybackEngine()
  const { router } = await renderApp({
    path,
    db,
    frame,
    playbackEngine: engine,
    store,
    sync,
    density,
    wrap: (app) => <AnalyticsProvider client={analytics}>{app}</AnalyticsProvider>,
  })
  return { db, engine, router, analytics }
}

const more = () => page.getByRole('main').getByRole('button', { name: MORE_ACTIONS })
/** The page's Listen and Details tabs. */
const PAGE_TABLIST = '[role="tablist"]'
const tab = (name: string) => page.getByRole('tab', { name, exact: true })
const showDetails = async () => {
  await tab(DETAILS).click()
  await expect.element(tab(DETAILS)).toHaveAttribute('aria-selected', 'true')
}
const heading = (name: string) => page.getByRole('heading', { level: 1, name, exact: true })
const dock = () => page.getByRole('region', { name: PLAYER_REGION })
/**
 * Counts the copies a closing dock leaves sliding out over the page, each a fixed, inert
 * element on the body, from now until the test ends, since one leaves again once it has slid.
 */
function watchDockGhosts(): () => number {
  let ghosts = 0
  const observer = new MutationObserver((records) => {
    for (const record of records)
      for (const node of record.addedNodes)
        if (
          node instanceof HTMLElement &&
          node.inert &&
          node.getAttribute('aria-hidden') === 'true' &&
          node.style.position === 'fixed'
        )
          ghosts++
  })
  observer.observe(document.body, { childList: true })
  onTestFinished(() => observer.disconnect())
  return () => ghosts
}
const practicePanel = () => page.getByRole('tabpanel', { name: LISTEN })
const practicePause = () => practicePanel().getByRole('button', { name: PAUSE, exact: true })
/** Presses practice's Play once its audio is ready. */
async function playFromPractice() {
  const play = practicePanel().getByRole('button', { name: PLAY, exact: true })
  await expect.element(play).not.toHaveAttribute('aria-disabled', 'true')
  await play.click()
}
const rowPlay = (label: string) =>
  page
    .getByRole('main', { name: TUNE })
    .getByRole('row', { name: new RegExp(label) })
    .first()
    .getByRole('button', { name: playName(label), exact: true })
const planSheetShown = (analytics: ReturnType<typeof recordingAnalytics>) =>
  analytics.sends().filter((send) => send.name === 'premium_offer_shown')
const PAGE_PLAN_OVERLAY = {
  name: 'premium_offer_shown',
  props: { reason: 'recordings', action: 'open_recording' },
}

/** Plays `label` from its row's play control on the tune page. */
async function playFromRow(label: string) {
  await rowPlay(label).click()
  await expect.element(dock()).toBeVisible()
}

it('compact: lists Listen first and opens on it, never on the tab used last', async () => {
  const { router } = await mount(recordingPath(TUNE_PATH, 'rA'))
  await expect.element(tab(LISTEN)).toHaveAttribute('aria-selected', 'true')
  const names = () =>
    [...document.querySelectorAll(`${PAGE_TABLIST} [role="tab"]`)].map(
      (element) => element.textContent,
    )
  await expect.poll(names).toEqual([LISTEN, DETAILS])
  await showDetails()

  await act(() => router.navigate(TUNE_PATH))
  await expect.element(tab(LISTEN)).not.toBeInTheDocument()
  await act(() => router.navigate(recordingPath(TUNE_PATH, 'rA')))
  await expect.element(tab(LISTEN)).toHaveAttribute('aria-selected', 'true')
})

it('wide: shows practice with the attributes column and no tabs', async () => {
  await mount(recordingPath(TUNE_PATH, 'rA'), WIDE)
  await expect.element(page.getByRole('complementary', { name: DETAILS })).toBeVisible()
  await expect.poll(() => document.querySelector(PAGE_TABLIST)).toBeNull()
  await expect.poll(() => document.querySelector('[data-player-layout]')).not.toBeNull()
})

it('folds to tabs when its column is narrow', async () => {
  // The widest content column leaves the detail column too narrow for practice beside it.
  localStorage.setItem('crosstune.columnWidth', '480')
  await mount(recordingPath(TUNE_PATH, 'rA'), { width: 1100, height: 800 })
  await expect.element(tab(DETAILS)).toBeVisible()
  await expect.element(page.getByRole('complementary', { name: DETAILS })).not.toBeInTheDocument()
})

it('opening a page leaves playback alone', async () => {
  const { router, engine } = await mount(TUNE_PATH, WIDE)
  await playFromRow(FAST)
  await expect.poll(() => engine.getState().playing).toBe(true)

  await act(() => router.navigate(recordingPath(TUNE_PATH, 'rB')))
  await expect.element(heading(SLOW)).toBeVisible()
  await expect.element(dock().getByRole('button', { name: OPEN_RECORDING(FAST) })).toBeVisible()
  await expect.poll(() => engine.getState().playing).toBe(true)
})

it("writes the play of what plays while another recording's wide page shows", async () => {
  const realNow = Date.now.bind(Date)
  let aheadMs = 0
  const clock = vi.spyOn(Date, 'now').mockImplementation(() => realNow() + aheadMs)
  onTestFinished(() => clock.mockRestore())
  const { db, router, engine } = await mount(TUNE_PATH, WIDE)
  await playFromRow(FAST)
  await expect.poll(() => engine.getState().playing).toBe(true)

  await act(() => router.navigate(recordingPath(TUNE_PATH, 'rB')))
  await playerShown()
  aheadMs += 20_000
  await dock().getByRole('button', { name: CLOSE_PLAYER }).click()

  await expect
    .poll(async () => (await db.play_events.toArray()).map((play) => play.recording_id))
    .toEqual(['rA'])
})

it("reports a play from practice as from the recording's page", async () => {
  const { analytics, engine, router } = await mount(recordingPath(TUNE_PATH, 'rA'))
  await playFromPractice()
  await expect.poll(() => engine.getState().playing).toBe(true)
  await act(() => router.navigate(TUNE_PATH))
  // Stopped only after practice hands its play back, so every report is in by then.
  await expect.poll(() => engine.getState().playing).toBe(false)
  await expect
    .poll(() =>
      analytics
        .sends()
        .filter((send) => send.name === 'playback_ended')
        .map((send) => (send.props as { source: string }).source),
    )
    .toEqual(['recording'])
})

it('plays on practice with no dock, and stops once the page goes', async () => {
  const { engine, router } = await mount(recordingPath(TUNE_PATH, 'rA'))
  await playFromPractice()
  await expect.poll(() => engine.getState().playing).toBe(true)
  await expect.element(practicePause()).toBeVisible()
  await expect.element(dock()).not.toBeInTheDocument()
  // No list plays, so practice has no list controls.
  await expect
    .element(practicePanel().getByRole('button', { name: NEXT_TUNE }))
    .not.toBeInTheDocument()

  const ghosts = watchDockGhosts()
  await act(() => router.navigate(TUNE_PATH))
  await expect.element(rowPlay(FAST)).toBeVisible()
  await expect.poll(() => engine.getState().playing).toBe(false)
  await expect.element(dock()).not.toBeInTheDocument()
  // A dock that never showed slides nothing out as the playback stops.
  expect(ghosts()).toBe(0)
})

it('stops its playback when another tab opens', async () => {
  const { engine } = await mount(recordingPath(TUNE_PATH, 'rA'))
  await playFromPractice()
  await expect.poll(() => engine.getState().playing).toBe(true)
  await page
    .getByRole('navigation', { name: TAB_BAR })
    .getByRole('link', { name: RECORDINGS.label })
    .click()
  await expect.element(heading(FAST)).not.toBeInTheDocument()
  await expect.poll(() => engine.getState().playing).toBe(false)
  await expect.element(dock()).not.toBeInTheDocument()
})

it('keeps its playback with no dock across a tab switch, Trim, and the fold', async () => {
  // The widest content column folds the page at 1100 px and leaves it wide at 1600 px.
  localStorage.setItem('crosstune.columnWidth', '480')
  const { engine } = await mount(recordingPath(TUNE_PATH, 'rA'), { width: 1100, height: 800 })
  await tab(LISTEN).click()
  await playFromPractice()
  await expect.poll(() => engine.getState().playing).toBe(true)
  await expect.element(dock()).not.toBeInTheDocument()
  // An unload counts as a load, so an unchanged count says the recording stayed loaded.
  const loads = engine.loads

  await showDetails()
  await expect.element(dock()).not.toBeInTheDocument()
  await tab(LISTEN).click()
  await expect.element(practicePause()).toBeVisible()

  await more().click()
  await page.getByRole('menuitem', { name: TRIM }).click()
  await expect.element(page.getByRole('slider', { name: START_HANDLE })).toBeVisible()
  await expect.element(dock()).not.toBeInTheDocument()
  await page.getByRole('dialog', { name: TRIM }).getByRole('button', { name: CANCEL }).click()
  await expect.element(heading(FAST)).toBeVisible()

  await page.viewport(1600, 800)
  await expect.element(page.getByRole('complementary', { name: DETAILS })).toBeVisible()
  await page.viewport(1100, 800)
  await expect.element(tab(DETAILS)).toBeVisible()
  await expect.element(dock()).not.toBeInTheDocument()
  expect(engine.loads).toBe(loads)
  expect(engine.getState().lengthMs).toBeGreaterThan(0)
})

it("hides the dock on the page of a row's playback, and plays on with the dock after it", async () => {
  const { engine, router } = await mount(TUNE_PATH)
  await playFromRow(FAST)
  await expect.poll(() => engine.getState().playing).toBe(true)

  await act(() => router.navigate(recordingPath(TUNE_PATH, 'rA')))
  await expect.element(heading(FAST)).toBeVisible()
  await expect.element(dock()).not.toBeInTheDocument()
  await expect.element(practicePause()).toBeVisible()
  // Pausing and resuming on the page leaves the playback the row's.
  await practicePause().click()
  await playFromPractice()
  await expect.poll(() => engine.getState().playing).toBe(true)

  await act(() => router.navigate(TUNE_PATH))
  await expect.element(dock().getByRole('button', { name: OPEN_RECORDING(FAST) })).toBeVisible()
  await expect.poll(() => engine.getState().playing).toBe(true)
})

it("expand opens the loaded recording's page on Listen", async () => {
  const { router } = await mount(TUNE_PATH)
  await playFromRow(SLOW)
  await dock()
    .getByRole('button', { name: OPEN_RECORDING(SLOW) })
    .click()
  await expect.poll(() => router.state.location.pathname).toBe(recordingPath(TUNE_PATH, 'rB'))
  await expect.element(tab(LISTEN)).toHaveAttribute('aria-selected', 'true')
})

it('leaves when the recording is deleted', async () => {
  const { db, router } = await mount(recordingPath(RECORDINGS.root, 'rA'))
  await expect.element(heading(FAST)).toBeVisible()
  await db.recordings.update('rA', { deleted_at: '2026-02-01T00:00:00.000Z' })
  await expect.poll(() => router.state.location.pathname).toBe(RECORDINGS.root)
})

it('offline, with no audio on this device, edits but shows why it cannot play', async () => {
  vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
  const { db } = await mount(recordingPath(TUNE_PATH, 'rA'), PHONE, {
    before: (db) => db.recording_files.update('rA', { blob: null }),
  })
  await showDetails()
  const details = page.getByRole('tabpanel', { name: DETAILS })
  await details.getByRole('button', { name: new RegExp(`^${PLAYERS_LABEL}, `) }).click()
  await page
    .getByRole('dialog', { name: PLAYERS_LABEL })
    .getByRole('combobox', { name: PLAYERS_LABEL })
    .fill('Offline player')
  await userEvent.keyboard('{Enter}')
  await expect.poll(async () => (await db.recordings.get('rA'))?.players).toBe('Offline player')

  await tab(LISTEN).click()
  const practice = practicePanel()
  await expect
    .element(practice.getByRole('button', { name: PLAY, exact: true }))
    .toHaveAttribute('aria-disabled', 'true')
  await expect.element(practice.getByText(OFFLINE, { exact: true })).toBeVisible()
})

it('back returns to the list it came from', async () => {
  const { router } = await mount(RECORDINGS.root)
  await act(() => router.navigate(recordingPath(RECORDINGS.root, 'rA')))
  await expect.element(heading(FAST)).toBeVisible()
  await page.getByRole('main').getByRole('link', { name: RECORDINGS.label, exact: true }).click()
  await expect.poll(() => router.state.location.pathname).toBe(RECORDINGS.root)
  expect(router.state.historyAction).toBe('POP')
})

it('sends recording_page_opened with the layout', async () => {
  const { analytics } = await mount(recordingPath(RECORDINGS.root, 'rA'))
  const opened = () => analytics.sends().filter((send) => send.name === 'recording_page_opened')
  await expect.poll(opened).toEqual([
    {
      name: 'recording_page_opened',
      props: { recording_id: 'rA', layout: 'practice', source: 'recordings' },
    },
  ])
  await showDetails()
  await expect.poll(opened).toHaveLength(1)
})

/** Plays `label` from its row on the tune page, at its own speed and pitch. */
async function playAtItsSettings(engine: ReturnType<typeof fakePlaybackEngine>) {
  await playFromRow(FAST)
  await expect.poll(() => engine.getState().playing).toBe(true)
  await expect.poll(() => engine.getState().speedPercent).toBe(80)
  await expect.poll(() => engine.getState().pitchCents).toBe(-200)
}

const fastAtItsSettings = (db: CrosstuneDb) =>
  db.recordings.update('rA', { speed_percent: 80, pitch_cents: -200 })

it("trims another recording's page without touching what plays", async () => {
  const { router, engine } = await mount(TUNE_PATH, WIDE, { before: fastAtItsSettings })
  await playAtItsSettings(engine)
  await act(() => router.navigate(recordingPath(TUNE_PATH, 'rB')))
  await more().click()
  await page.getByRole('menuitem', { name: TRIM }).click()
  await expect.element(page.getByRole('slider', { name: START_HANDLE })).toBeVisible()
  await expect
    .element(dock().getByRole('button', { name: OPEN_RECORDING(FAST) }))
    .not.toBeInTheDocument()
  await expect.poll(() => engine.getState().speedPercent).toBe(80)
  await expect.poll(() => engine.getState().pitchCents).toBe(-200)

  await page.getByRole('dialog', { name: TRIM }).getByRole('button', { name: CANCEL }).click()
  await expect.element(heading(SLOW)).toBeVisible()
  await expect.element(dock().getByRole('button', { name: OPEN_RECORDING(FAST) })).toBeVisible()
  await expect.poll(() => engine.getState().speedPercent).toBe(80)
  await expect.poll(() => engine.getState().pitchCents).toBe(-200)
  await expect.poll(() => engine.getState().playing).toBe(true)
})

it('folds by its own width in the split frame', async () => {
  await mount(recordingPath(TUNE_PATH, 'rA'), { width: 1050, height: 800 })
  await expect.element(page.getByRole('complementary', { name: DETAILS })).toBeVisible()
  await expect.poll(() => document.querySelector(PAGE_TABLIST)).toBeNull()
})

/** A row of the catalog list beside the page, holding focus. */
async function focusCatalogRow() {
  const row = page.getByRole('region', { name: destination('catalog').label }).getByRole('row')
  await expect.element(row.first()).toBeVisible()
  const element = row.first().element() as HTMLElement
  element.focus()
  await expect.poll(() => document.activeElement).toBe(element)
}

it('leaves a key pressed in the list beside it to the list', async () => {
  const { db } = await mount(recordingPath(TUNE_PATH, 'rA'), WIDE)
  await playerShown()
  press('n')
  await expect.poll(async () => (await liveLoops(db, 'rA')).length).toBe(1)
  await focusCatalogRow()
  await userEvent.keyboard('{Delete}')
  await userEvent.keyboard('{Escape}')
  await expect.poll(async () => (await liveLoops(db, 'rA')).length).toBe(1)
})

it('leaves Delete and digits pressed on an attribute row to the row', async () => {
  const { db } = await mount(recordingPath(TUNE_PATH, 'rA'), WIDE)
  await playerShown()
  press('n')
  // Shows once the new loop is selected and read, which Delete and the digits act on.
  await expect
    .element(page.getByRole('button', { name: REPEAT_LOOP(loopName(null, 0, 0)), exact: true }))
    .toBeVisible()
  const row = page
    .getByRole('complementary', { name: DETAILS })
    .getByRole('button', { name: new RegExp(`^${PLAYERS_LABEL}, `) })
    .element() as HTMLElement
  const pressOn = (target: Element, key: string) => {
    const event = new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true })
    target.dispatchEvent(event)
    return event.defaultPrevented
  }
  // Practice takes a key it acts on, so a key it leaves alone is never prevented.
  expect(pressOn(row, 'Delete')).toBe(false)
  expect(pressOn(row, '1')).toBe(false)
  expect(pressOn(document.body, 'Delete')).toBe(true)
  await expect.poll(async () => (await liveLoops(db, 'rA')).length).toBe(0)
})

it("lets N from the list beside it reach the app's new tune", async () => {
  const { db, router } = await mount(recordingPath(TUNE_PATH, 'rA'), WIDE)
  await expect.poll(() => document.querySelector('[data-player-layout]')).not.toBeNull()
  await focusCatalogRow()
  await userEvent.keyboard('n')
  await expect.poll(() => router.state.location.pathname).toBe(NEW_TUNE_PATH)
  expect(await liveLoops(db, 'rA')).toHaveLength(0)
})

it('back from a tune shown in Recordings returns to that tune', async () => {
  const { router } = await mount(`${RECORDINGS.root}/t1`)
  await page.getByRole('button', { name: PRACTICE_BUTTON, exact: true }).click()
  await expect.poll(() => router.state.location.pathname).toBe(recordingPath(RECORDINGS.root, 'rA'))
  await page.getByRole('main').getByRole('link', { name: 'Old Joe Clark', exact: true }).click()
  await expect.poll(() => router.state.location.pathname).toBe(`${RECORDINGS.root}/t1`)
  expect(router.state.historyAction).toBe('POP')
})

it('back still returns to the tune in Recordings after its row reopens the page', async () => {
  const { router } = await mount(`${RECORDINGS.root}/t1`, WIDE)
  await page.getByRole('button', { name: PRACTICE_BUTTON, exact: true }).click()
  await expect.poll(() => router.state.location.pathname).toBe(recordingPath(RECORDINGS.root, 'rA'))
  await page
    .getByRole('row', { name: new RegExp(FAST) })
    .first()
    .getByText(FAST, { exact: true })
    .click()
  await expect.poll(() => router.state.historyAction).toBe('REPLACE')
  // Wide shows no Back, so the entry's own record of where Back goes stands in for it.
  expect(entryOf(router.state.location.state).from).toBe(`${RECORDINGS.root}/t1`)
})

const waveformScaled = () =>
  expect
    .poll(() => document.querySelector<HTMLElement>('[data-practice-waveform]')?.dataset.pxPerS)
    .toBeTruthy()

/** Waits for Listen's scrubber to know the recording's length. */
const playerShown = () =>
  expect
    .poll(() =>
      Number(
        document
          .querySelector(`[role="slider"][aria-label="${WAVEFORM_LABEL}"]`)
          ?.getAttribute('aria-valuemax'),
      ),
    )
    .toBeGreaterThan(0)

const pxPerS = () => document.querySelector<HTMLElement>('[data-practice-waveform]')?.dataset.pxPerS
const repeatNewLoop = () =>
  page.getByRole('button', { name: REPEAT_LOOP(loopName(null, 0, 0)), exact: true })

/** The Loops tool, which opens and closes loop editing. */
const loopsTool = () =>
  page.getByRole('main').getByRole('button', { name: new RegExp(`^${LOOPS_LABEL}`) })

/** Zooms practice in and selects a new loop, and returns the zoomed scale. */
async function zoomAndSelectLoop(): Promise<string | undefined> {
  await waveformScaled()
  const opened = pxPerS()
  press('=', { metaKey: true })
  await expect.poll(pxPerS).not.toBe(opened)
  press('n')
  await expect.element(repeatNewLoop()).toBeVisible()
  return pxPerS()
}

it('keeps the zoom and the selected loop from Listen to Details and back', async () => {
  await mount(recordingPath(TUNE_PATH, 'rA'))
  await tab(LISTEN).click()
  await loopsTool().click()
  const zoomed = await zoomAndSelectLoop()
  await tab(DETAILS).click()
  await expect.element(tab(DETAILS)).toHaveAttribute('aria-selected', 'true')
  await tab(LISTEN).click()
  await expect.element(repeatNewLoop()).toBeVisible()
  await expect.poll(pxPerS).toBe(zoomed)
  await expect.element(loopsTool()).toHaveAttribute('aria-pressed', 'true')
})

it("leaves practice's keys alone while Details shows", async () => {
  await mount(recordingPath(TUNE_PATH, 'rA'))
  await tab(LISTEN).click()
  await playerShown()
  await showDetails()
  expect(press('ArrowRight').defaultPrevented).toBe(false)
  await tab(LISTEN).click()
  await expect
    .element(page.getByRole('slider', { name: WAVEFORM_LABEL }))
    .toHaveAttribute('aria-valuenow', '0')
})

it('keeps the zoom, the selected loop, and the playhead across the fold', async () => {
  // The widest content column folds the page at 1100 px and leaves it wide at 1600 px.
  localStorage.setItem('crosstune.columnWidth', '480')
  await mount(recordingPath(TUNE_PATH, 'rA'), { width: 1100, height: 800 })
  await tab(LISTEN).click()
  await loopsTool().click()
  const zoomed = await zoomAndSelectLoop()
  const playhead = page.getByRole('slider', { name: WAVEFORM_LABEL })
  press('ArrowRight')
  await expect.element(playhead).not.toHaveAttribute('aria-valuenow', '0')
  const at = playhead.element().getAttribute('aria-valuenow')

  await page.viewport(1600, 800)
  await expect.element(page.getByRole('complementary', { name: DETAILS })).toBeVisible()
  await expect.element(repeatNewLoop()).toBeVisible()
  await expect.element(playhead).toHaveAttribute('aria-valuenow', at)

  await page.viewport(1100, 800)
  await expect.element(tab(LISTEN)).toHaveAttribute('aria-selected', 'true')
  await expect.element(repeatNewLoop()).toBeVisible()
  await expect.element(playhead).toHaveAttribute('aria-valuenow', at)
  await expect.poll(pxPerS).toBe(zoomed)
  await expect.element(loopsTool()).toHaveAttribute('aria-pressed', 'true')
})

it("hears practice's keys at once after the dock's Expand opens it", async () => {
  const { db, router } = await mount(TUNE_PATH, WIDE)
  await playFromRow(SLOW)
  await dock()
    .getByRole('button', { name: OPEN_RECORDING(SLOW) })
    .click()
  await playerShown()
  await userEvent.keyboard('n')
  await expect.poll(async () => (await liveLoops(db, 'rB')).length).toBe(1)
  expect(router.state.location.pathname).toBe(recordingPath(TUNE_PATH, 'rB'))
})

it("hears practice's keys after a press on the Listen tab", async () => {
  const { db, router } = await mount(recordingPath(TUNE_PATH, 'rA'))
  await tab(LISTEN).click()
  await playerShown()
  await userEvent.keyboard('n')
  await expect.poll(async () => (await liveLoops(db, 'rA')).length).toBe(1)
  expect(router.state.location.pathname).toBe(recordingPath(TUNE_PATH, 'rA'))
})

const LAYOUTS = [
  ['wide', WIDE],
  ['tabbed', PHONE],
] as const
const overlayHeading = () => page.getByRole('heading', { level: 2, name: LAPSED_PREMIUM_TITLE })
const pagePlay = () => page.getByRole('main').getByRole('button', { name: PLAY, exact: true })
const menuItem = (name: string) => page.getByRole('menuitem', { name, exact: true })
const isVisible = (element: Element) => element.checkVisibility()
/** Whether focus can land on `element`, which it cannot inside an inert subtree. */
function takesFocus(element: Element): boolean {
  ;(element as HTMLElement).focus()
  return document.activeElement === element
}

it.each(LAYOUTS)(
  "covers a lapsed account's recording with the Plan sheet (%s)",
  async (_, frame) => {
    const { analytics } = await mount(recordingPath(TUNE_PATH, 'rA'), frame, { lapsed: true })
    await expect.element(overlayHeading()).toBeVisible()
    // The overlay says why; the covered page says nothing about Premium.
    await expect
      .poll(() => page.getByText(PREMIUM_RECORDINGS_TITLE).elements().some(isVisible))
      .toBe(false)
    await expect.element(pagePlay()).toHaveAttribute('aria-disabled', 'true')
    await expect.poll(() => takesFocus(pagePlay().element())).toBe(false)
    await expect.poll(() => planSheetShown(analytics)).toEqual([PAGE_PLAN_OVERLAY])
  },
)

it.each([
  { plan: 'premium', lapsed: false },
  { plan: 'lapsed', lapsed: true },
])('fetches audio held only on the server on a plan that plays it ($plan)', async ({ lapsed }) => {
  const download = vi.fn(async (_id: string) => null)
  const peaks = vi.fn(async (_id: string) => null)
  const { router } = await mount(recordingPath(TUNE_PATH, 'rB'), PHONE, {
    lapsed,
    sync: { download, peaks },
    before: (db) => db.recording_files.update('rA', { blob: null }),
  })
  // The plan has read before the page under test mounts.
  await expect.element(lapsed ? overlayHeading() : heading(SLOW)).toBeVisible()
  await act(() => router.navigate(recordingPath(TUNE_PATH, 'rA')))

  // Peaks are asked for in the same commit that would start the download.
  await expect.poll(() => peaks.mock.calls.some(([id]) => id === 'rA')).toBe(true)
  await expect.poll(() => download.mock.calls.some(([id]) => id === 'rA')).toBe(!lapsed)
})

it.each(LAYOUTS)('keeps the header live (%s)', async (layout, frame) => {
  // Share shows only where the browser can share files.
  Object.defineProperty(navigator, 'canShare', { value: () => true, configurable: true })
  onTestFinished(() => void delete (navigator as { canShare?: unknown }).canShare)
  const { router } = await mount(recordingPath(RECORDINGS.root, 'rA'), frame, { lapsed: true })
  await expect.element(overlayHeading()).toBeVisible()
  await expect.element(more()).toBeEnabled()
  await more().click()
  for (const name of [GO_TO_TUNE, SHARE, DOWNLOAD, DELETE])
    await expect.element(menuItem(name)).toBeVisible()
  for (const name of [PLAY_FIRST_IN_LISTS, DONT_PLAY_FIRST, TRIM, SPLIT])
    await expect.element(menuItem(name)).not.toBeInTheDocument()
  await userEvent.keyboard('{Escape}')
  await expect.element(menuItem(DOWNLOAD)).not.toBeInTheDocument()
  // Wide has no Back: the list stays beside the page.
  if (layout === 'tabbed') {
    await page.getByRole('main').getByRole('link', { name: RECORDINGS.label }).click()
    await expect.poll(() => router.state.location.pathname).toBe(RECORDINGS.root)
    await act(() => router.navigate(recordingPath(RECORDINGS.root, 'rA')))
    await expect.element(overlayHeading()).toBeVisible()
  }
  await page.getByRole('link', { name: CATALOG.label, exact: true }).click()
  await expect.poll(() => router.state.location.pathname).toBe(CATALOG.root)
})

it.each(LAYOUTS)("the overlay's export opens the Download sheet (%s)", async (_, frame) => {
  await mount(recordingPath(TUNE_PATH, 'rA'), frame, {
    lapsed: true,
    // Audio on the server only, so the export fetches it in its sheet.
    before: (db) => db.recording_files.update('rA', { blob: null }),
  })
  // A page's Plan sheet offers its own recording, never everything.
  await expect
    .element(page.getByRole('button', { name: EXPORT_EVERYTHING }))
    .not.toBeInTheDocument()
  await page.getByRole('button', { name: EXPORT_THIS_RECORDING }).click()
  await expect.element(page.getByRole('dialog', { name: DOWNLOAD })).toBeVisible()
  await expect.element(overlayHeading()).toBeVisible()
})

it.each(LAYOUTS)('a store that cannot answer says so on the overlay (%s)', async (_, frame) => {
  await mount(recordingPath(TUNE_PATH, 'rA'), frame, {
    lapsed: true,
    store: fakeStore({ offers: () => Promise.reject(new Error('unreachable')) }),
  })
  await expect.element(page.getByText(SUBSCRIBE_UNAVAILABLE_TITLE)).toBeVisible()
  await expect.element(page.getByRole('alertdialog')).not.toBeInTheDocument()
})

it('the overlay subscribes at once, and sells nothing more before the plan follows', async () => {
  const purchase = vi.fn<Store['purchase']>(async () => 'completed')
  const { analytics } = await mount(recordingPath(TUNE_PATH, 'rA'), PHONE, {
    lapsed: true,
    store: fakeStore({ purchase }),
  })
  // The confirmation toast has the same words, so every check stays inside the overlay.
  const overlay = page.getByRole('region', { name: LAPSED_PREMIUM_TITLE })
  const subscribe = overlay.getByRole('button', { name: SUBSCRIBE, exact: true })
  await expect.element(subscribe).toBeEnabled()
  await subscribe.click()

  await expect.poll(() => purchase.mock.calls).toEqual([['annual']])
  await expect
    .poll(() => analytics.sends().filter((send) => send.name === 'purchase_started'))
    .toEqual([{ name: 'purchase_started', props: { period: 'annual', action: 'open_recording' } }])
  await expect.element(overlay.getByText(SUBSCRIBED, { exact: true })).toBeVisible()
  await expect.element(subscribe).not.toBeInTheDocument()
})

it.each(LAYOUTS)('a failed delete shows its error over the overlay (%s)', async (_, frame) => {
  const { db } = await mount(recordingPath(TUNE_PATH, 'rA'), frame, {
    lapsed: true,
    // A delete keeps audio the server does not have, so only an uploaded file is removed.
    before: (db) => db.recording_files.update('rA', { local_state: 'uploaded' }),
  })
  await expect.element(overlayHeading()).toBeVisible()
  // Only a delete removes audio, so no background read or write can take this failure.
  vi.spyOn(db.recording_files, 'delete').mockRejectedValueOnce(new Error('Disk full'))
  await more().click()
  await menuItem(DELETE).click()
  await page.getByRole('alertdialog').getByRole('button', { name: DELETE }).click()
  const shown = page.getByRole('alert').filter({ hasText: 'Disk full' })
  await expect.element(shown).toBeVisible()
  // The closing question leaves the page inert for a moment; the covered body stays inert.
  await expect.element(shown).toSatisfy((alert) => alert?.closest('[inert]') === null)
})

it.each(LAYOUTS)(
  'a plan that turns free mid-trim leaves the editor for the overlay (%s)',
  async (_, frame) => {
    const { db } = await mount(recordingPath(TUNE_PATH, 'rA'), frame, {
      before: (seeded) => seeded.recordings.bulkPut(oldestRecordings()),
    })
    await more().click()
    await menuItem(TRIM).click()
    await expect.element(page.getByRole('slider', { name: START_HANDLE })).toBeVisible()
    await db.entitlements.put(
      entitlementRow({ premium_source: 'stripe', premium_expires_at: '2026-01-01T00:00:00.000Z' }),
    )
    await expect.element(overlayHeading()).toBeVisible()
    await expect.element(page.getByRole('slider', { name: START_HANDLE })).not.toBeInTheDocument()
  },
)

it('never covers the page of a loaded recording that loses its place', async () => {
  const { db, analytics, router } = await mount(recordingPath(TUNE_PATH, 'rA'), PHONE, {
    before: async (seeded) => {
      await seeded.recordings.bulkPut(oldestRecordings(4))
      await seeded.entitlements.put(entitlementRow())
    },
  })
  await playFromPractice()
  await expect.element(practicePause()).toBeVisible()
  await db.recordings.bulkPut(oldestRecordings())
  await practicePause().click()
  await playFromPractice()
  await expect.element(practicePause()).toBeVisible()
  // Leaving the page stops its playback, and the tune then folds both recordings away.
  await act(() => router.navigate(TUNE_PATH))
  await expect.element(page.getByRole('button', { name: countRecordings(2) })).toBeVisible()
  expect(planSheetShown(analytics)).toEqual([])
})

it('stops trimming a loaded recording that loses its place', async () => {
  const { db, analytics } = await mount(recordingPath(TUNE_PATH, 'rA'), PHONE, {
    before: async (seeded) => {
      await seeded.recordings.bulkPut(oldestRecordings(4))
      await seeded.entitlements.put(entitlementRow())
    },
  })
  await playFromPractice()
  await more().click()
  await menuItem(TRIM).click()
  await expect.element(page.getByRole('slider', { name: START_HANDLE })).toBeVisible()
  await db.recordings.bulkPut(oldestRecordings())
  await expect.element(page.getByRole('slider', { name: START_HANDLE })).not.toBeInTheDocument()
  await more().click()
  await expect.element(menuItem(DELETE)).toBeVisible()
  await expect.element(menuItem(TRIM)).not.toBeInTheDocument()
  expect(planSheetShown(analytics)).toEqual([])
})

it.each(LAYOUTS)(
  'never covers the page of a recording deleted while open (%s)',
  async (_, frame) => {
    const { db, analytics, router } = await mount(recordingPath(TUNE_PATH, 'rA'), frame, {
      before: async (seeded) => {
        await seeded.recordings.bulkPut(oldestRecordings(3))
        await seeded.entitlements.put(entitlementRow())
      },
    })
    await expect.element(pagePlay()).not.toHaveAttribute('aria-disabled', 'true')
    await deleteRecording(db, 'rA')
    await expect.poll(() => router.state.location.pathname).toBe(TUNE_PATH)
    expect(planSheetShown(analytics)).toEqual([])
  },
)

const freePlanOverlayHeading = page.getByRole('heading', {
  level: 2,
  name: PREMIUM_RECORDINGS_TITLE,
})

it('leaves a failed recording with no audio uncovered with five others held', async () => {
  const { router, analytics } = await mount(recordingPath(TUNE_PATH, 'rB'), PHONE, {
    before: async (seeded) => {
      await seeded.recordings.bulkPut(oldestRecordings())
      await seeded.recordings.update('rA', { state: 'failed', playback_bytes: null })
      await seeded.entitlements.put(entitlementRow())
    },
  })
  // The sixth recording is covered only once the limit has been read.
  await expect.element(freePlanOverlayHeading).toBeVisible()
  await act(() => router.navigate(recordingPath(TUNE_PATH, 'rA')))
  await expect.element(freePlanOverlayHeading).not.toBeInTheDocument()
  await expect.element(heading(FAST)).toBeVisible()
  expect(planSheetShown(analytics)).toEqual([PAGE_PLAN_OVERLAY])
})

it('a plan that turns free mid-split leaves the editor of a recording that still plays', async () => {
  const { db } = await mount(recordingPath(TUNE_PATH, 'rA'))
  await more().click()
  await menuItem(SPLIT).click()
  await expect.element(page.getByRole('dialog', { name: SPLIT })).toBeVisible()
  await db.entitlements.put(entitlementRow())
  await expect.element(page.getByRole('dialog', { name: SPLIT })).not.toBeInTheDocument()
  await expect.element(pagePlay()).toBeVisible()
  await expect.element(overlayHeading()).not.toBeInTheDocument()
  await more().click()
  await expect.element(menuItem(TRIM)).toBeVisible()
  await expect.element(menuItem(SPLIT)).not.toBeInTheDocument()
})

it.each(LAYOUTS)('Escape leaves the overlay up (%s)', async (_, frame) => {
  const { router } = await mount(recordingPath(TUNE_PATH, 'rA'), frame, { lapsed: true })
  await expect.element(overlayHeading()).toBeVisible()
  await userEvent.keyboard('{Escape}')
  await userEvent.keyboard('{Escape}')
  await expect.element(overlayHeading()).toBeVisible()
  expect(router.state.location.pathname).toBe(recordingPath(TUNE_PATH, 'rA'))
})

it.each(LAYOUTS)('a purchase that lands removes the overlay (%s)', async (_, frame) => {
  const { db } = await mount(recordingPath(TUNE_PATH, 'rA'), frame, { lapsed: true })
  await expect.element(overlayHeading()).toBeVisible()
  await db.entitlements.put(
    entitlementRow({ premium_source: 'stripe', premium_expires_at: '2999-01-01T00:00:00.000Z' }),
  )
  await expect.element(overlayHeading()).not.toBeInTheDocument()
  await expect.element(pagePlay()).not.toHaveAttribute('aria-disabled', 'true')
  await expect.poll(() => takesFocus(pagePlay().element())).toBe(true)
})

it.each(LAYOUTS)('an unknown plan shows no overlay (%s)', async (_, frame) => {
  await mount(recordingPath(TUNE_PATH, 'rA'), frame)
  await expect.element(heading(FAST)).toBeVisible()
  await expect.element(pagePlay()).not.toHaveAttribute('aria-disabled', 'true')
  await expect.element(overlayHeading()).not.toBeInTheDocument()
})

it.each(LAYOUTS)(
  "More's Download opens over the overlay and focus returns to More (%s)",
  async (_, frame) => {
    await mount(recordingPath(TUNE_PATH, 'rA'), frame, {
      lapsed: true,
      // Audio on the server only, so Download fetches it in its sheet.
      before: (db) => db.recording_files.update('rA', { blob: null }),
    })
    await expect.element(overlayHeading()).toBeVisible()
    await more().click()
    await menuItem(DOWNLOAD).click()
    const sheet = page.getByRole('dialog', { name: DOWNLOAD })
    // The sheet refuses Escape while its fetch runs, so wait for the fetch to fail first.
    await expect.element(sheet.getByRole('alert')).toBeVisible()
    await userEvent.keyboard('{Escape}')
    await expect.element(sheet).not.toBeInTheDocument()
    await expect.element(more()).toHaveFocus()
    await expect.element(overlayHeading()).toBeVisible()
  },
)

it('opens wide straight into its layout, never drawing the tabs first', async () => {
  let tabsDrawn = false
  // Read from the added nodes, since tabs drawn and replaced in one task are gone by the time
  // the observer runs.
  const observer = new MutationObserver((records) => {
    for (const node of records.flatMap((record) => [...record.addedNodes])) {
      if (!(node instanceof Element)) continue
      if (node.matches(PAGE_TABLIST) || node.querySelector(PAGE_TABLIST)) {
        tabsDrawn = true
      }
    }
  })
  observer.observe(document.body, { childList: true, subtree: true })
  onTestFinished(() => observer.disconnect())
  await mount(recordingPath(TUNE_PATH, 'rA'), WIDE)
  await expect.element(page.getByRole('complementary', { name: DETAILS })).toBeVisible()
  await playerShown()
  const shown = document.querySelector('[data-player-layout]')
  await expect.element(page.getByRole('heading', { level: 1, name: FAST })).toBeVisible()
  expect(tabsDrawn).toBe(false)
  expect(document.querySelector('[data-player-layout]')).toBe(shown)
})

/** How far practice stops above the bottom of the pane area it shows in. */
function gapUnderPractice(): number | undefined {
  const surface = practice()
  const scroller = surface?.closest<HTMLElement>('[data-pane-scroller]')
  if (!surface || !scroller) return undefined
  const clearance = parseFloat(getComputedStyle(scroller).getPropertyValue('--float-clearance'))
  const areaBottom = scroller.getBoundingClientRect().bottom - (clearance || 0)
  return Math.round(areaBottom - surface.getBoundingClientRect().bottom)
}

const waveformHeight = () => waveform()?.getBoundingClientRect().height

it('wide: fills the page down to its bottom with the waveform at one height', async () => {
  await mount(recordingPath(TUNE_PATH, 'rA'), { width: 1440, height: 900 })
  await loopsTool().click()
  await waveformScaled()
  await expect.poll(gapUnderPractice).toBe(0)
  await expect.poll(waveformHeight).toBe(WAVEFORM_SLOT_PX)

  await page.viewport(1440, 1400)
  await expect.poll(gapUnderPractice).toBe(0)
  await expect.poll(waveformHeight).toBe(WAVEFORM_SLOT_PX)
})

it('compact: fills the Listen tab down to the page bottom', async () => {
  await mount(recordingPath(TUNE_PATH, 'rA'), { width: 390, height: 1200 })
  await tab(LISTEN).click()
  await loopsTool().click()
  await waveformScaled()
  await expect.poll(gapUnderPractice).toBe(0)
  await expect.poll(waveformHeight).toBe(WAVEFORM_SLOT_PX)
})

it('shortens a long back label instead of scrolling sideways on a phone zoomed to 200%', async () => {
  // A 390 px wide phone at 200% browser zoom lays out at half the width.
  const zoomed = { width: 195, height: 422 }
  const longName = 'The Old Joe Clark Breakdown in the Key of A, Second Setting'
  await mount(recordingPath(TUNE_PATH, 'rA'), zoomed, {
    density: 'touch',
    before: (db) => db.tunes.put(tuneRow('t1', longName)),
  })
  const back = page.getByRole('link', { name: longName, exact: true })
  await expect.element(back).toBeVisible()
  const scroller = back.element().closest<HTMLElement>('[data-pane-scroller]')!
  await expect.poll(() => scroller.scrollWidth <= scroller.clientWidth).toBe(true)
  await expect.element(more()).toBeVisible()
  expect(more().element().getBoundingClientRect().right).toBeLessThanOrEqual(zoomed.width)
})
