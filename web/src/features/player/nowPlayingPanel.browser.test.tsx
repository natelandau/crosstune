import { act } from 'react'
import { page } from 'vitest/browser'
import { expect, it, onTestFinished } from 'vitest'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalList, LocalListItem } from '../../db/types'
import { destination } from '../../layout/destinations'
import { COLUMN_DEFAULT } from '../../layout/listColumnWidth'
import type { Density } from '../../platform/density'
import { setTextSize, TEXT_SIZES } from '../../theme/appearance'
import { openTestDb } from '../../test/db'
import { recordingPage } from '../../test/practice'
import { fakePlaybackEngine, fakePlayer } from '../../test/providers'
import { renderApp } from '../../test/renderApp'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { linkRow, recordingFile, recordingRow, tuneRow, userTuneRow } from '../../test/rows'
import type { Player } from './usePlayer'
import {
  HIDE_NOW_PLAYING,
  NOW_PLAYING,
  NOW_PLAYING_PANEL_LABEL,
  OPEN_RECORDING_PAGE,
  QUEUE_PLACE,
  UP_NEXT,
} from './fullPlayerCopy'
import { NOW_PLAYING_PANEL_KEY } from './nowPlayingPanelState'
import { DOCK_TITLE_ROOM_REM, nowPlayingPanelMinWidth } from './nowPlayingPanelRoom'
import { NEXT_TUNE, PLAYER_REGION, PREVIOUS_TUNE, REPEAT_OFF } from './playerCopy'
import { SHUFFLE } from '../lists/listPlayCopy'
import { CLOSE_PLAYER, OPEN_RECORDING, PLAY } from './transportCopy'

// Wide enough for the panel beside the full bar.
const WIDE = { width: 1600, height: 800 }
// The narrowest wide frame, too narrow for the panel beside the full bar.
const NARROW_WIDE = { width: 1100, height: 800 }
const SPLIT = { width: 900, height: 800 }
const AT = '2026-01-01T00:00:00.000Z'
const LIST_NAME = 'Thursday jam'
const FIRST = 'Old Joe Clark recording'
const YOUTUBE_TITLE = 'Old Joe Clark on YouTube'

/** Thursday jam: three tunes, each with a three-second recording this device holds. */
async function seedList(db: CrosstuneDb) {
  const row = { created_at: AT, updated_at: AT, deleted_at: null, server_seq: 0 }
  const tunes = [
    ['t1', 'Old Joe Clark'],
    ['t2', 'Forked Deer'],
    ['t3', "Soldier's Joy"],
  ] as const
  for (const [position, [id, title]] of tunes.entries()) {
    await db.tunes.put(tuneRow(id, title))
    await db.user_tunes.put(userTuneRow(`u-${id}`, id))
    await db.recordings.put(
      recordingRow(`r-${id}`, {
        tune_id: id,
        label: `${title} recording`,
        duration_ms: 3000,
        source_duration_ms: 3000,
      }),
    )
    await db.recording_files.put(
      recordingFile(`r-${id}`, {
        blob: new Blob(['x'], { type: 'audio/mp4' }),
        local_duration_ms: 3000,
      }),
    )
    const item: LocalListItem = {
      id: `i-${id}`,
      ...row,
      list_id: 'l1',
      user_tune_id: `u-${id}`,
      position,
    }
    await db.list_items.put(item)
  }
  const list: LocalList = { id: 'l1', ...row, name: LIST_NAME, position: 0 }
  await db.lists.put(list)
}

/** A tune whose one source is a YouTube link, which plays in an embed. */
async function seedLink(db: CrosstuneDb) {
  await db.tunes.put(tuneRow('t9', 'Old Joe Clark'))
  await db.user_tunes.put(userTuneRow('u-t9', 't9'))
  await db.recording_links.put(
    linkRow('k1', 't9', {
      url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      provider: 'youtube',
      provider_ref: 'dQw4w9WgXcQ',
      title: YOUTUBE_TITLE,
    }),
  )
}

async function mount(
  path: string,
  seed: (db: CrosstuneDb) => Promise<unknown>,
  {
    player,
    frame = WIDE,
    density,
  }: { player?: Player; frame?: typeof WIDE; density?: Density } = {},
) {
  const db = openTestDb()
  await seed(db)
  const engine = fakePlaybackEngine()
  const analytics = recordingAnalytics()
  const app = await renderApp({
    path,
    db,
    frame,
    playbackEngine: engine,
    player,
    density,
    wrap: (root) => <AnalyticsProvider client={analytics}>{root}</AnalyticsProvider>,
  })
  return { ...app, db, engine, analytics }
}

const bar = () => page.getByRole('region', { name: PLAYER_REGION })
const panel = () => page.getByRole('complementary', { name: NOW_PLAYING })
const panelButton = () => bar().getByRole('button', { name: NOW_PLAYING, exact: true })
const stored = () => localStorage.getItem(NOW_PLAYING_PANEL_KEY)
const listPlay = () => page.getByRole('button', { name: PLAY, exact: true })

async function startList() {
  await expect.element(listPlay()).toBeEnabled()
  await listPlay().click()
  await expect.element(bar()).toBeVisible()
}

it.each([
  ['the panel button', panelButton],
  ["the bar's item", () => bar().getByRole('button', { name: NOW_PLAYING_PANEL_LABEL(FIRST) })],
])(
  '%s opens and closes the panel, and Hide Now Playing keeps the list playing',
  async (_, control) => {
    const { engine } = await mount('/lists/l1', seedList)
    await startList()

    await control().click()
    await expect.element(panel()).toBeVisible()
    expect(stored()).toBe('open')
    await control().click()
    await expect.element(panel()).not.toBeInTheDocument()
    expect(stored()).toBe('closed')

    await control().click()
    await panel().getByRole('button', { name: HIDE_NOW_PLAYING, exact: true }).click()
    await expect.element(panel()).not.toBeInTheDocument()
    await expect.poll(() => document.activeElement).toBe(panelButton().element())
    expect(engine.getState().playing).toBe(true)
  },
)

it('Close Player in the panel ends the list like the bar does, and returns focus to the Play button that started it', async () => {
  const { engine, analytics } = await mount('/lists/l1', seedList)
  await startList()
  await panelButton().click()
  await panel().getByRole('button', { name: CLOSE_PLAYER, exact: true }).click()
  await expect.element(panel()).not.toBeInTheDocument()
  await expect.element(bar()).not.toBeInTheDocument()
  await expect.poll(() => engine.getState().playing).toBe(false)
  await expect
    .poll(() => analytics.sends().filter((send) => send.name === 'playlist_ended'))
    .toEqual([
      {
        name: 'playlist_ended',
        props: { ended_by: 'closed', count_bucket: expect.any(String), list_id: 'l1' },
      },
    ])
  await expect.poll(() => document.activeElement).toBe(listPlay().element())
})

it('the dock title and the panel button disclose the panel', async () => {
  await mount('/lists/l1', seedList)
  await startList()
  const controls = [
    bar().getByRole('button', { name: NOW_PLAYING_PANEL_LABEL(FIRST) }),
    panelButton(),
  ]
  for (const control of controls) {
    await expect.element(control).toHaveAttribute('aria-expanded', 'false')
  }

  await panelButton().click()
  await expect.element(panel()).toBeVisible()
  const panelId = panel().element().id
  expect(panelId).not.toBe('')
  for (const control of controls) {
    await expect.element(control).toHaveAttribute('aria-expanded', 'true')
    await expect.element(control).toHaveAttribute('aria-controls', panelId)
  }
})

it('the panel stays open across pages', async () => {
  localStorage.setItem(NOW_PLAYING_PANEL_KEY, 'open')
  const { router } = await mount('/lists/l1', seedList)
  // Nothing plays, so nothing shows in the panel's place.
  await expect.element(listPlay()).toBeEnabled()
  expect(panel().query()).toBeNull()

  await startList()
  await expect.element(panel()).toBeVisible()
  const elsewhere = destination('recordings').root
  await act(() => router.navigate(elsewhere))
  await expect.poll(() => router.state.location.pathname).toBe(elsewhere)
  await expect.element(panel()).toBeVisible()

  // The playing recording's own page ends the list, so the panel has nothing to show.
  await panel().getByRole('button', { name: OPEN_RECORDING_PAGE, exact: true }).click()
  await expect.element(recordingPage().getByRole('heading', { level: 1 })).toHaveTextContent(FIRST)
  await expect.element(panel()).not.toBeInTheDocument()
})

it('the panel shows the playing item and Up Next', async () => {
  await mount('/lists/l1', seedList)
  await startList()
  await panelButton().click()

  await expect.element(panel().getByRole('heading', { name: FIRST })).toBeVisible()
  await expect
    .element(panel().getByRole('button', { name: OPEN_RECORDING_PAGE, exact: true }))
    .toBeVisible()
  await expect
    .element(panel().getByRole('link', { name: QUEUE_PLACE(LIST_NAME, 1, 3) }))
    .toBeVisible()
  const upNext = panel().getByRole('grid', { name: UP_NEXT })
  await expect.element(upNext.getByRole('row', { name: /Forked Deer/ })).toBeVisible()
  await expect.element(upNext.getByRole('row', { name: /Soldier's Joy/ })).toBeVisible()
})

it('opening and closing the panel keeps the same embed iframe', async () => {
  const { db } = await mount('/catalog/t9', seedLink)
  await page.getByRole('row', { name: new RegExp(YOUTUBE_TITLE) }).click()
  await expect.poll(() => document.querySelector('iframe')).not.toBeNull()
  const frame = document.querySelector('iframe')!
  const parent = frame.parentElement
  const src = frame.src
  const within = (outer: Element) => {
    const shown = frame.getBoundingClientRect()
    const over = outer.getBoundingClientRect()
    return shown.height > 0 && shown.top >= over.top && shown.bottom <= over.bottom
  }

  await panelButton().click()
  await expect.poll(() => within(panel().element())).toBe(true)
  await panel().getByRole('button', { name: HIDE_NOW_PLAYING, exact: true }).click()
  await expect.element(panel()).not.toBeInTheDocument()
  await expect.poll(() => within(bar().element())).toBe(true)

  expect(document.querySelectorAll('iframe')).toHaveLength(1)
  expect(frame.isConnected).toBe(true)
  expect(frame.parentElement).toBe(parent)
  expect(frame.src).toBe(src)
  expect(await db.play_events.count()).toBe(1)
})

it("a tap on the bar's item after a recording page play opens the recording page", async () => {
  const player = fakePlayer({
    item: { kind: 'recording', id: 'r-t1' },
    appliesSavedSettings: true,
  })
  const { router } = await mount('/lists/l1', seedList, { player })

  await bar()
    .getByRole('button', { name: OPEN_RECORDING(FIRST) })
    .click()
  await expect.element(recordingPage().getByRole('heading', { level: 1 })).toHaveTextContent(FIRST)
  expect(router.state.location.pathname).toMatch(/\/r-t1$/)
  expect(panel().query()).toBeNull()
})

it.each([
  ['split', SPLIT],
  ['a wide window too narrow for the panel beside the full bar', NARROW_WIDE],
])(
  'at %s the bar opens the full player, and the panel waits for room',
  async (_frameName, frame) => {
    localStorage.setItem(NOW_PLAYING_PANEL_KEY, 'open')
    const { engine } = await mount('/lists/l1', seedList, { frame })
    await startList()
    expect(panel().query()).toBeNull()

    await bar()
      .getByRole('button', { name: OPEN_RECORDING(FIRST) })
      .click()
    const sheet = page.getByRole('dialog', { name: FIRST })
    await expect.element(sheet).toBeVisible()
    expect(panel().query()).toBeNull()

    await page.viewport(WIDE.width, WIDE.height)
    await expect.element(sheet).not.toBeInTheDocument()
    await expect.element(panel()).toBeVisible()

    // Narrowing again puts the panel away and leaves the list playing.
    await page.viewport(frame.width, frame.height)
    await expect.element(panel()).not.toBeInTheDocument()
    expect(engine.getState().playing).toBe(true)
    await bar().getByRole('button', { name: NOW_PLAYING, exact: true }).click()
    await expect.element(sheet).toBeVisible()
  },
)

it('sends player_opened as the person opens the panel, not as a stored open one restores', async () => {
  localStorage.setItem(NOW_PLAYING_PANEL_KEY, 'open')
  const { analytics } = await mount('/lists/l1', seedList)
  await startList()
  await expect.element(panel()).toBeVisible()
  expect(analytics.sends()).not.toContainEqual(expect.objectContaining({ name: 'player_opened' }))

  await panelButton().click()
  await expect.element(panel()).not.toBeInTheDocument()
  await panelButton().click()
  await expect.element(panel()).toBeVisible()
  expect(analytics.sends().filter((send) => send.name === 'player_opened')).toEqual([
    { name: 'player_opened', props: { presentation: 'panel', queue: 'playlist', source: 'list' } },
  ])
})

it.each<Density>(['pointer', 'touch'])(
  'the fullest dock bar fits beside the panel at the narrowest window that shows it, with %s',
  async (density) => {
    setTextSize(TEXT_SIZES.at(-1)!)
    onTestFinished(() => setTextSize('regular'))
    const rootFontSize = parseFloat(getComputedStyle(document.documentElement).fontSize)
    const width = Math.ceil(
      nowPlayingPanelMinWidth({ rootFontSize, listColumnWidth: COLUMN_DEFAULT, density }),
    )
    localStorage.setItem(NOW_PLAYING_PANEL_KEY, 'open')
    // A recording in a list: the bar with the most controls.
    await mount('/lists/l1', seedList, { frame: { width, height: 800 }, density })
    await startList()
    await expect.element(panel()).toBeVisible()
    for (const name of [SHUFFLE, REPEAT_OFF]) {
      await expect.element(bar().getByRole('button', { name, exact: true })).toBeVisible()
    }

    const dockBar = document.querySelector<HTMLElement>('[data-dock-bar]')!
    const barBox = dockBar.getBoundingClientRect()
    const panelLeft = panel().element().getBoundingClientRect().left
    expect(dockBar.scrollWidth).toBeLessThanOrEqual(dockBar.clientWidth)
    const controls = [...dockBar.querySelectorAll('button, [role="slider"]')]
    expect(controls.length).toBeGreaterThan(0)
    for (const control of controls) {
      const box = control.getBoundingClientRect()
      const name = control.getAttribute('aria-label') ?? control.textContent
      expect(box.left, name ?? '').toBeGreaterThanOrEqual(barBox.left)
      expect(box.right, name ?? '').toBeLessThanOrEqual(Math.min(barBox.right, panelLeft))
      expect(box.width, name ?? '').toBeGreaterThan(0)
    }
  },
)

it.each([
  ['a narrow dock bar drops', NARROW_WIDE, false],
  ['a wide dock bar keeps', WIDE, true],
])('%s Shuffle and Repeat and keeps the title readable', async (_case, frame, keeps) => {
  setTextSize(TEXT_SIZES.at(-1)!)
  onTestFinished(() => setTextSize('regular'))
  await mount('/lists/l1', seedList, { frame })
  await startList()
  expect(panel().query()).toBeNull()

  const control = (name: string) => bar().getByRole('button', { name, exact: true })
  await expect.element(control(PREVIOUS_TUNE)).toBeVisible()
  await expect.element(control(NEXT_TUNE)).toBeVisible()
  for (const name of [SHUFFLE, REPEAT_OFF]) {
    if (keeps) await expect.element(control(name)).toBeVisible()
    else await expect.element(control(name)).not.toBeInTheDocument()
  }
  const rootFontSize = parseFloat(getComputedStyle(document.documentElement).fontSize)
  const title = bar().getByRole('button', { name: new RegExp(FIRST) })
  await expect
    .poll(() => title.element().getBoundingClientRect().width)
    .toBeGreaterThanOrEqual(DOCK_TITLE_ROOM_REM * rootFontSize)
})

it.each([SHUFFLE, REPEAT_OFF])(
  'focus on %s moves to a dock control as the dock bar narrows past it',
  async (name) => {
    setTextSize(TEXT_SIZES.at(-1)!)
    onTestFinished(() => setTextSize('regular'))
    await mount('/lists/l1', seedList)
    await startList()
    const toggle = bar().getByRole('button', { name, exact: true })
    await expect.element(toggle).toBeVisible()
    toggle.element().focus()

    await page.viewport(NARROW_WIDE.width, NARROW_WIDE.height)
    await expect.element(toggle).not.toBeInTheDocument()
    expect(document.activeElement).not.toBe(document.body)
    expect(bar().element().contains(document.activeElement)).toBe(true)
  },
)
