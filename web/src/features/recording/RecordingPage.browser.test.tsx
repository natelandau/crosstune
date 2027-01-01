import { LOOPS_LABEL } from '../../ui/player/playerToolCopy'
import { act } from 'react'
import { expect, it, onTestFinished, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { deleteRecording } from '../../commands/recordings'
import type { CrosstuneDb } from '../../db/schema'
import { destination } from '../../layout/destinations'
import { recordingPath, tuneHomePath } from '../../layout/tuneHome'
import { openTestDb } from '../../test/db'
import { fakePlaybackEngine, testSession } from '../../test/providers'
import {
  entitlementRow,
  oldestRecordings,
  recordingFile,
  recordingRow,
  tuneRow,
  userTuneRow,
  userSettingsRow,
} from '../../test/rows'
import { renderApp } from '../../test/renderApp'
import { EDIT_TITLE } from '../../ui/RenamableTitle'
import { PHONE, WIDE } from '../../test/practice'
import { TAB_BAR } from '../../layout/tabs'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { PLAYER_REGION } from '../player/playerCopy'
import { CLOSE_PLAYER, OPEN_RECORDING, PAUSE, PLAY, REPEAT_LOOP } from '../player/transportCopy'
import { OPEN_RECORDING_PAGE } from '../player/fullPlayerCopy'
import { loopName } from '../../domain/loopModel'
import { WAVEFORM_LABEL } from '../practice/practiceCopy'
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
import { PLAY_FIRST_IN_LISTS } from '../tune/playSourceText'
import { playName } from '../recordings/recordingNames'
import { TUNE } from '../tune/tunePageCopy'
import { liveLoops } from '../../test/recordings'
import { practice, press } from '../../test/practice'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { NEW_TUNE_PATH } from '../../layout/tuneHome'
import { TRIM } from '../practice/trimCopy'
import { START_HANDLE } from '../practice/TrimStrip'
import { CANCEL, DONE } from '../../ui/confirmCopy'
import { NAME_LABEL } from '../names/namesCopy'
import { PRACTICE as PRACTICE_BUTTON } from '../tune/tuneActionsCopy'
import { DETAILS, LINK_TO_TUNE, LINKED_TUNE_LABEL, LISTEN } from './recordingPageCopy'
import { entryOf } from './recordingPageState'
import { withRecordingsView, type RecordingsView } from '../../layout/recordingsView'
import { OFFLINE } from '../../sync/labels'
import { NOTES_LABEL, PLAYERS_LABEL } from '../recordings/recordingsCopy'
import { countRecordings } from '../../text/format'
import { RECORDING_NAME_LABEL } from '../recordings/recordingCopy'
import type { Instrument } from '../../api/vocabulary'
import { settingsId } from '../../commands/settings'
import type { LocalRecording } from '../../db/types'
import { capoLabel, tuningLabel } from '../../domain/instruments'
import { ADD_DETAIL, CAPO_MENU } from '../tune/attributeCopy'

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
/** Details under practice on a wide page. */
const wideDetails = () => page.getByRole('region', { name: DETAILS, exact: true })
const linkedTuneName = new RegExp(`^${LINKED_TUNE_LABEL}, `)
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

it('wide page shows practice then Details without tabs', async () => {
  await mount(recordingPath(TUNE_PATH, 'rA'), WIDE)
  const details = wideDetails()
  await expect
    .element(details.getByRole('heading', { level: 2, name: DETAILS, exact: true }))
    .toBeVisible()
  await expect.element(page.getByCss(PAGE_TABLIST)).not.toBeInTheDocument()
  await expect.element(page.getByCss('[data-practice]')).toBeInTheDocument()
  expect(
    practice()!.compareDocumentPosition(details.element()) & Node.DOCUMENT_POSITION_FOLLOWING,
  ).toBeTruthy()
  await expect.element(details.getByRole('button', { name: linkedTuneName })).toBeVisible()
  // Its sections head under Details, one level down.
  await expect
    .element(details.getByRole('heading', { level: 3, name: NOTES_LABEL, exact: true }))
    .toBeVisible()
})

it('folds to tabs when its column is narrow', async () => {
  // The widest content column leaves the detail column too narrow for the wide layout.
  localStorage.setItem('crosstune.columnWidth', '480')
  await mount(recordingPath(TUNE_PATH, 'rA'), { width: 1100, height: 800 })
  await expect.element(tab(DETAILS)).toBeVisible()
  await expect.element(wideDetails()).not.toBeInTheDocument()
})

it('opening a page leaves playback alone', async () => {
  const { router, engine } = await mount(TUNE_PATH, WIDE)
  await playFromRow(FAST)
  await expect.poll(() => engine.getState().playing).toBe(true)

  await act(() => router.navigate(recordingPath(TUNE_PATH, 'rB')))
  await expect.element(heading(SLOW)).toBeVisible()
  await expect.element(dock().getByText(FAST, { exact: true })).toBeVisible()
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
  await expect.element(wideDetails()).toBeVisible()
  await page.viewport(1100, 800)
  await expect.element(tab(DETAILS)).toBeVisible()
  await expect.element(dock()).not.toBeInTheDocument()
  expect(engine.loads).toBe(loads)
  expect(engine.getState().lengthMs).toBeGreaterThan(0)
})

it("ends a tune queue's playback on the page of its recording, which no dock then shows", async () => {
  const { engine, router } = await mount(TUNE_PATH)
  await playFromRow(FAST)
  await expect.poll(() => engine.getState().playing).toBe(true)

  await act(() => router.navigate(recordingPath(TUNE_PATH, 'rA')))
  await expect.element(heading(FAST)).toBeVisible()
  await expect.element(dock()).not.toBeInTheDocument()
  await expect.poll(() => engine.getState().playing).toBe(false)

  await act(() => router.navigate(TUNE_PATH))
  await expect.element(rowPlay(FAST)).toBeVisible()
  await expect.element(dock()).not.toBeInTheDocument()
})

it("Open Recording in the full player opens the loaded recording's page on Listen", async () => {
  const { router } = await mount(TUNE_PATH)
  await playFromRow(SLOW)
  await dock()
    .getByRole('button', { name: OPEN_RECORDING(SLOW) })
    .click()
  await page
    .getByRole('dialog', { name: SLOW })
    .getByRole('button', { name: OPEN_RECORDING_PAGE, exact: true })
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
  const players = page.getByRole('dialog', { name: PLAYERS_LABEL })
  await players.getByRole('textbox', { name: NAME_LABEL }).fill('Offline player')
  await userEvent.keyboard('{Enter}')
  await players.getByRole('button', { name: DONE, exact: true }).click()
  await expect
    .poll(async () => (await db.recordings.get('rA'))?.player_names)
    .toEqual(['Offline player'])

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

it('stays closed when the musician leaves as the page reports that it opened', async () => {
  const { analytics, router } = await mount(RECORDINGS.root)
  // The page is still on screen when it reports, though the router has moved on.
  onTestFinished(
    analytics.onEvent((name) => {
      if (name === 'recording_page_opened') void router.navigate(RECORDINGS.root)
    }),
  )
  await act(() => router.navigate(recordingPath(RECORDINGS.root, 'rA')))
  await expect
    .poll(() => analytics.sends().map(({ name }) => name))
    .toContain('recording_page_opened')
  await expect
    .element(page.getByRole('main', { name: RECORDINGS.label, exact: true }))
    .toBeVisible()
  expect(address(router)).toBe(RECORDINGS.root)
})

/** Plays `label` from its row on the tune page, at its own speed and pitch. */
const slowAtItsSettings = (db: CrosstuneDb) =>
  db.recordings.update('rB', { speed_percent: 80, pitch_cents: -200 })

it("trims another recording's page without touching what plays", async () => {
  const { router, engine } = await mount(TUNE_PATH, WIDE, { before: slowAtItsSettings })
  await playFromRow(FAST)
  await expect.poll(() => engine.getState().playing).toBe(true)
  await act(() => router.navigate(recordingPath(TUNE_PATH, 'rB')))
  await more().click()
  await page.getByRole('menuitem', { name: TRIM }).click()
  await expect.element(page.getByRole('slider', { name: START_HANDLE })).toBeVisible()
  await expect.element(dock().getByText(FAST, { exact: true })).not.toBeInTheDocument()

  await page.getByRole('dialog', { name: TRIM }).getByRole('button', { name: CANCEL }).click()
  await expect.element(heading(SLOW)).toBeVisible()
  await expect.element(dock().getByText(FAST, { exact: true })).toBeVisible()
  await expect.poll(() => engine.getState().playing).toBe(true)
  // The page's own speed and pitch never reach what plays, which plays as recorded.
  expect(engine.getState()).toMatchObject({ speedPercent: 100, pitchCents: 0 })
})

it('folds by its own width in the split frame', async () => {
  await mount(recordingPath(TUNE_PATH, 'rA'), { width: 1050, height: 800 })
  await expect.element(wideDetails()).toBeVisible()
  await expect.element(page.getByCss(PAGE_TABLIST)).not.toBeInTheDocument()
})

/** A row of the catalog list beside the page, holding focus. */
async function focusCatalogRow() {
  const row = page.getByRole('region', { name: destination('catalog').label }).getByRole('row')
  await expect.element(row.first()).toBeVisible()
  const element = row.first().element() as HTMLElement
  element.focus()
  await expect.element(element).toHaveFocus()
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
  const row = wideDetails()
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
  await expect.element(page.getByCss('[data-player-layout]')).toBeInTheDocument()
  await focusCatalogRow()
  await userEvent.keyboard('n')
  await expect.poll(() => router.state.location.pathname).toBe(NEW_TUNE_PATH)
  expect(await liveLoops(db, 'rA')).toHaveLength(0)
})

const address = ({ state }: { state: { location: { pathname: string; search: string } } }) =>
  state.location.pathname + state.location.search

it.each<RecordingsView>(['list', 'map'])(
  'back from a tune shown in Recordings returns to that tune, on the %s view',
  async (view) => {
    const tune = withRecordingsView(`${RECORDINGS.root}/t1`, view)
    const { router } = await mount(tune)
    await page.getByRole('button', { name: PRACTICE_BUTTON, exact: true }).click()
    await expect
      .poll(() => address(router))
      .toBe(withRecordingsView(recordingPath(RECORDINGS.root, 'rA'), view))
    await page.getByRole('main').getByRole('link', { name: 'Old Joe Clark', exact: true }).click()
    await expect.poll(() => address(router)).toBe(tune)
    expect(router.state.historyAction).toBe('POP')
  },
)

const backToRecordings = () =>
  page.getByRole('main').getByRole('link', { name: RECORDINGS.label, exact: true })

/** Opens the recording's page from its row beside the map view, then narrows to a phone. */
async function openFromMapView() {
  const { router } = await mount(withRecordingsView(RECORDINGS.root, 'map'), WIDE)
  await page
    .getByRole('row', { name: new RegExp(FAST) })
    .first()
    .getByText(FAST, { exact: true })
    .click()
  await expect
    .poll(() => address(router))
    .toBe(withRecordingsView(recordingPath(RECORDINGS.root, 'rA'), 'map'))
  await page.viewport(PHONE.width, PHONE.height)
  await expect.element(heading(FAST)).toBeVisible()
  return router
}

it('walks back to the map view a recording opened from', async () => {
  const router = await openFromMapView()
  await backToRecordings().click()
  await expect.poll(() => address(router)).toBe(withRecordingsView(RECORDINGS.root, 'map'))
  expect(router.state.historyAction).toBe('POP')
})

it('does not walk back to the map view once the page shows the list', async () => {
  const router = await openFromMapView()
  await act(() =>
    router.navigate(recordingPath(RECORDINGS.root, 'rA'), {
      replace: true,
      state: router.state.location.state,
    }),
  )
  await expect.poll(() => address(router)).toBe(recordingPath(RECORDINGS.root, 'rA'))
  await backToRecordings().click()
  await expect.poll(() => address(router)).toBe(RECORDINGS.root)
  expect(router.state.historyAction).toBe('REPLACE')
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
  await expect.element(wideDetails()).toBeVisible()
  await expect.element(repeatNewLoop()).toBeVisible()
  await expect.element(playhead).toHaveAttribute('aria-valuenow', at)

  await page.viewport(1100, 800)
  await expect.element(tab(LISTEN)).toHaveAttribute('aria-selected', 'true')
  await expect.element(repeatNewLoop()).toBeVisible()
  await expect.element(playhead).toHaveAttribute('aria-valuenow', at)
  await expect.poll(pxPerS).toBe(zoomed)
  await expect.element(loopsTool()).toHaveAttribute('aria-pressed', 'true')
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
  for (const name of [PLAY_FIRST_IN_LISTS, TRIM, SPLIT])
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
  await expect.element(wideDetails()).toBeVisible()
  await playerShown()
  const shown = document.querySelector('[data-player-layout]')
  await expect.element(page.getByRole('heading', { level: 1, name: FAST })).toBeVisible()
  expect(tabsDrawn).toBe(false)
  expect(document.querySelector('[data-player-layout]')).toBe(shown)
})

it.each([
  {
    case: 'a long back label',
    tune: 'The Old Joe Clark Breakdown in the Key of A, Second Setting',
    recording: FAST,
  },
  // Imported recordings take their name from the file name, which can have no spaces.
  { case: 'a one-word title', tune: 'Old Joe Clark', recording: 'Jam_at_Toms_2026-09-24_take' },
])(
  'fits $case without scrolling sideways on a phone zoomed to 200%',
  async ({ tune, recording }) => {
    // A 390 px wide phone at 200% browser zoom lays out at half the width.
    const zoomed = { width: 195, height: 422 }
    await mount(recordingPath(TUNE_PATH, 'rA'), zoomed, {
      density: 'touch',
      before: async (db) => {
        await db.tunes.put(tuneRow('t1', tune))
        await db.recordings.update('rA', { label: recording })
      },
    })
    await expect.element(heading(recording)).toBeVisible()
    const scroller = heading(recording).element().closest<HTMLElement>('[data-pane-scroller]')!
    await expect.poll(() => scroller.scrollWidth <= scroller.clientWidth).toBe(true)
    await expect.element(more()).toBeVisible()
    expect(more().element().getBoundingClientRect().right).toBeLessThanOrEqual(zoomed.width)
  },
)

/** The header's button that opens the recording's tune, named for the tune. */
const tuneLink = (title: string) =>
  page.getByRole('main').getByRole('button', { name: title, exact: true })

it('the tune link opens the tune', async () => {
  const { router } = await mount(recordingPath(RECORDINGS.root, 'rA'), PHONE, { density: 'touch' })
  await expect.element(heading(FAST)).toBeVisible()
  const link = tuneLink('Old Joe Clark')
  await expect.element(link).toBeVisible()
  // Above the title, so the tune reads first.
  expect(
    link.element().compareDocumentPosition(heading(FAST).element()) &
      Node.DOCUMENT_POSITION_FOLLOWING,
  ).toBeTruthy()
  // The link's touch area stops short of the title, so a tap on the title renames it.
  const top = heading(FAST).element().getBoundingClientRect()
  expect(
    heading(FAST)
      .element()
      .contains(document.elementFromPoint(top.left + 4, top.top + 1)),
  ).toBe(true)
  await link.click()
  await expect.poll(() => router.state.location.pathname).toBe(tuneHomePath('t1'))
})

it('a held-back recording keeps its tune link and cannot be renamed from the header', async () => {
  // At pointer density, where an editable title has a Rename button.
  const { router } = await mount(recordingPath(RECORDINGS.root, 'rA'), PHONE, {
    density: 'pointer',
    lapsed: true,
  })
  await expect.element(overlayHeading()).toBeVisible()
  await heading(FAST).click()
  expect(page.getByRole('textbox', { name: RECORDING_NAME_LABEL }).query()).toBeNull()
  expect(page.getByRole('button', { name: `${EDIT_TITLE} ${FAST}` }).query()).toBeNull()
  await tuneLink('Old Joe Clark').click()
  await expect.poll(() => router.state.location.pathname).toBe(tuneHomePath('t1'))
})

it('a recording whose tune is deleted shows no tune link', async () => {
  await mount(recordingPath(RECORDINGS.root, 'rA'), PHONE, {
    before: (db) => db.tunes.update('t1', { deleted_at: '2026-02-01T00:00:00.000Z' }),
  })
  await expect.element(heading(FAST)).toBeVisible()
  await expect.element(tuneLink('Old Joe Clark')).not.toBeInTheDocument()
})

it.each([
  { case: 'a new name', typed: 'Reel time', redated: false, saved: 'Reel time' },
  { case: 'unchanged', typed: null, redated: false, saved: null },
  { case: 'emptied', typed: '', redated: false, saved: null },
  // The shown date changes under the open field, as a sync can; the stand-in is still no name.
  { case: 'unchanged while its date changes', typed: null, redated: true, saved: null },
])('renaming an unnamed recording from the header: $case', async ({ typed, redated, saved }) => {
  const { db, analytics } = await mount(recordingPath(RECORDINGS.root, 'rA'), PHONE, {
    density: 'touch',
    before: (db) => db.recordings.update('rA', { label: null }),
  })
  const title = page.getByRole('main').getByRole('heading', { level: 1 })
  await expect.poll(() => title.query()?.textContent).toBeTruthy()
  const titleElement = title.element()
  const shown = titleElement.textContent!
  await title.click()
  const field = page.getByRole('textbox', { name: RECORDING_NAME_LABEL })
  // The field starts from the title the page shows.
  await expect.element(field).toHaveValue(shown)
  if (redated) {
    await db.recordings.update('rA', { recorded_at: '2026-03-04T15:00:00.000Z' })
    await expect.poll(() => titleElement.textContent).not.toBe(shown)
  }
  if (typed !== null) await field.fill(typed)
  await userEvent.keyboard('{Enter}')
  await expect.element(field).not.toBeInTheDocument()
  const renamed = () => analytics.sends().filter((send) => send.name === 'recording_renamed')
  if (saved === null) {
    expect((await db.recordings.get('rA'))?.label).toBeNull()
    expect(renamed()).toEqual([])
  } else {
    await expect.poll(async () => (await db.recordings.get('rA'))?.label).toBe(saved)
    await expect
      .poll(renamed)
      .toEqual([{ name: 'recording_renamed', props: { origin: 'recorded', recording_id: 'rA' } }])
  }
})

const linkedTuneRow = () => page.getByRole('button', { name: linkedTuneName })

it.each([
  { case: 'unfiled', before: (db: CrosstuneDb) => db.recordings.update('rA', { tune_id: null }) },
  {
    // The recording keeps the deleted tune's id, which the page reads as no tune.
    case: 'filed under a deleted tune',
    before: (db: CrosstuneDb) => db.tunes.update('t1', { deleted_at: '2026-02-01T00:00:00.000Z' }),
  },
])('link to tune opens the tune picker: $case', async ({ before }) => {
  await mount(recordingPath(RECORDINGS.root, 'rA'), PHONE, { before })
  await showDetails()
  const details = page.getByRole('tabpanel', { name: DETAILS })
  await expect.element(details.getByText(PLAYERS_LABEL, { exact: true })).toBeVisible()
  expect(linkedTuneRow().query()).toBeNull()
  await details.getByRole('button', { name: LINK_TO_TUNE, exact: true }).click()
  await expect.element(page.getByRole('dialog', { name: LINKED_TUNE_LABEL })).toBeVisible()
})

it('a filed recording offers its Linked Tune row, not Link to Tune…', async () => {
  await mount(recordingPath(RECORDINGS.root, 'rA'), PHONE)
  await showDetails()
  await expect.element(linkedTuneRow()).toBeVisible()
  expect(page.getByRole('button', { name: LINK_TO_TUNE, exact: true }).query()).toBeNull()
})

it('notes save to their own recording', async () => {
  const { db } = await mount(recordingPath(RECORDINGS.root, 'rA'), WIDE)
  // Every notes value written to B, so a stray save B's own saves later overwrite still shows.
  const writtenToB: (string | null)[] = []
  const record = (changes: { notes?: string | null }, key: unknown) => {
    if (key === 'rB' && 'notes' in changes) writtenToB.push(changes.notes ?? null)
  }
  db.recordings.hook('updating', record)
  onTestFinished(() => db.recordings.hook('updating').unsubscribe(record))
  await expect.element(heading(FAST)).toBeVisible()
  const notes = page.getByRole('main').getByRole('textbox', { name: NOTES_LABEL })
  await notes.click()
  await userEvent.keyboard('Tune the A down')
  // Opened straight from the list, while the field still has focus and its saves are landing.
  await page
    .getByRole('row', { name: new RegExp(SLOW) })
    .first()
    .getByText(SLOW, { exact: true })
    .click()
  await expect.element(heading(SLOW)).toBeVisible()
  await expect.poll(async () => (await db.recordings.get('rA'))?.notes).toBe('Tune the A down')
  await expect.element(notes).toHaveValue('')
  // B's own save lands after any save queued before it, so every write to B is then recorded.
  await notes.click()
  await userEvent.keyboard('Slow it down')
  await expect.poll(async () => (await db.recordings.get('rB'))?.notes).toBe('Slow it down')
  expect(
    writtenToB.every((written) => written !== null && 'Slow it down'.startsWith(written)),
  ).toBe(true)
  expect(writtenToB).not.toHaveLength(0)
  expect((await db.recordings.get('rA'))?.notes).toBe('Tune the A down')
})

it('sets a banjo tuning and capo from Details, leaving the rest as it was', async () => {
  const unknown = { tuning: 'GDAD' }
  const tuneTunings = { violin: { tuning: 'GDAE' } }
  const { db, analytics } = await mount(recordingPath(TUNE_PATH, 'rA'), PHONE, {
    before: async (db) => {
      await db.user_settings.put(
        userSettingsRow(settingsId(testSession.userId), { instruments: ['five_string_banjo'] }),
      )
      await db.tunes.update('t1', { tunings: tuneTunings })
      // An instrument from a newer server, which this client's types do not allow.
      const tunings = { hurdy_gurdy: unknown } as LocalRecording['tunings']
      await db.recordings.update('rA', { tunings })
    },
  })
  const played = new Set<Instrument>(['five_string_banjo'])
  const label = tuningLabel('five_string_banjo', played)
  const stored = async () => (await db.recordings.get('rA'))?.tunings
  await showDetails()
  await page.getByRole('button', { name: ADD_DETAIL, exact: true }).click()
  await page.getByRole('menuitem', { name: label, exact: true }).click()
  const editor = page.getByRole('dialog', { name: label })
  await editor.getByRole('combobox', { name: label }).fill('Open G')
  await page.getByRole('option', { name: 'Open G (gDGBD)', exact: true }).click()
  await expect
    .poll(stored)
    .toEqual({ hurdy_gurdy: unknown, five_string_banjo: { tuning: 'Open G (gDGBD)' } })
  await editor.getByRole('button', { name: DONE, exact: true }).click()
  await expect.element(editor).not.toBeInTheDocument()

  const tuningRow = page.getByRole('button', { name: `${label}, Open G (gDGBD)`, exact: true })
  await expect.element(tuningRow).toHaveFocus()
  await tuningRow.click()
  const menuItem = (name: string) => page.getByRole('menu').last().getByText(name, { exact: true })
  await menuItem(CAPO_MENU).click()
  await menuItem('2').click()
  await expect
    .poll(stored)
    .toEqual({ hurdy_gurdy: unknown, five_string_banjo: { tuning: 'Open G (gDGBD)', capo: 2 } })
  await expect
    .element(page.getByRole('button', { name: `${capoLabel('five_string_banjo', played)}, 2` }))
    .toBeVisible()
  expect((await db.tunes.get('t1'))?.tunings).toEqual(tuneTunings)
  const edited = analytics.sends().filter((send) => send.name === 'recording_details_edited')
  expect(edited.map((send) => send.props)).toEqual(
    Array(2).fill({ fields_changed: ['tunings'], origin: 'recorded', recording_id: 'rA' }),
  )
})

it('renames a tuning row when the musician starts to play the other banjo', async () => {
  const setPlayed = (db: CrosstuneDb, instruments: Instrument[]) =>
    db.user_settings.put(userSettingsRow(settingsId(testSession.userId), { instruments }))
  const { db } = await mount(recordingPath(TUNE_PATH, 'rA'), PHONE, {
    before: async (db) => {
      await setPlayed(db, ['five_string_banjo'])
      await db.recordings.update('rA', {
        tunings: { five_string_banjo: { tuning: 'Sawmill (gDGCD)' } },
      })
    },
  })
  await showDetails()
  const tuningRow = (label: string) =>
    page.getByRole('button', { name: `${label}, Sawmill (gDGCD)`, exact: true })
  await expect.element(tuningRow('Banjo Tuning')).toBeVisible()
  await setPlayed(db, ['five_string_banjo', 'tenor_banjo'])
  await expect.element(tuningRow('5\u2011String Banjo Tuning')).toBeVisible()
  await expect.element(tuningRow('Banjo Tuning')).not.toBeInTheDocument()
})
