import { act } from 'react'
import { page, userEvent } from 'vitest/browser'
import { expect, it, vi } from 'vitest'
import type { CrosstuneDb } from '../../db/schema'
import type { Density } from '../../platform/density'
import { longPress } from '../../test/gestures'
import type { LocalList, LocalListItem, LocalRecording } from '../../db/types'
import { REMOVE } from '../lists/listsCopy'
import { NOW_PLAYING } from './fullPlayerCopy'
import { PLAYER_REGION } from './playerCopy'
import { CLOSE_PLAYER, OPEN_RECORDING, PAUSE, PLAY, PROGRESS, STOP } from './transportCopy'
import { ELAPSED } from '../../ui/player/PlayerTimes'
import { formatDuration } from '../../text/format'
import { playName } from '../recordings/recordingNames'
import { openTestDb } from '../../test/db'
import { fakePlaybackEngine } from '../../test/providers'
import { linkRow, recordingFile, recordingRow, tuneRow, userTuneRow } from '../../test/rows'
import { destination } from '../../layout/destinations'

import { renderApp } from '../../test/renderApp'
import { TUNE } from '../tune/tunePageCopy'
import { UNDO } from '../../ui/Toast'
import { TAB_BAR } from '../../layout/tabs'
import { TUNE_LIST } from '../catalog/catalogCopy'
import { VIDEO_HEIGHT_PX } from './playerHeight'

const PHONE = { width: 390, height: 844 }
// Wide enough for the Now Playing panel beside the full bar.
const WIDE = { width: 1600, height: 800 }
// A short window keeps the phone frame, and leaves an embed less room than it asks for.
const PHONE_LANDSCAPE = { width: 844, height: 390 }

const CATALOG = destination('catalog')

const AT = '2026-01-01T00:00:00.000Z'
const RECORDING_LABEL = 'Fast recording'

async function seedTune(db: CrosstuneDb, id: string, title: string) {
  await db.tunes.put(tuneRow(id, title))
  await db.user_tunes.put(userTuneRow(`u-${id}`, id))
}

/** A recording of `tuneId` this device holds, three seconds long, so it plays at once. */
async function seedRecording(db: CrosstuneDb, tuneId: string, extra: Partial<LocalRecording> = {}) {
  await db.recordings.put(
    recordingRow('r1', {
      tune_id: tuneId,
      label: RECORDING_LABEL,
      duration_ms: 3000,
      source_duration_ms: 3000,
      ...extra,
    }),
  )
  await db.recording_files.put(
    recordingFile('r1', {
      blob: new Blob(['x'], { type: 'audio/mp4' }),
      local_duration_ms: 3000,
    }),
  )
}

const YOUTUBE_TITLE = 'Old Joe Clark on YouTube'

/** A tune with a YouTube link, which plays in an embed. */
async function seedLink(db: CrosstuneDb) {
  await seedTune(db, 't1', 'Old Joe Clark')
  await db.recording_links.put(
    linkRow('k1', 't1', {
      url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      provider: 'youtube',
      provider_ref: 'dQw4w9WgXcQ',
      title: YOUTUBE_TITLE,
    }),
  )
}

async function playLink() {
  await tunePage()
    .getByRole('row', { name: new RegExp(YOUTUBE_TITLE) })
    .click()
  await expect.element(player()).toBeVisible()
}

/** Thursday jam: Old Joe Clark, whose recording plays, then Forked Deer. */
async function seedList(db: CrosstuneDb) {
  const row = { created_at: AT, updated_at: AT, deleted_at: null, server_seq: 0 }
  const list: LocalList = { id: 'l1', ...row, name: 'Thursday jam', position: 0 }
  const item = (id: string, tuneId: string, position: number): LocalListItem => ({
    id,
    ...row,
    list_id: 'l1',
    user_tune_id: `u-${tuneId}`,
    position,
  })
  await seedTune(db, 't1', 'Old Joe Clark')
  await seedTune(db, 't2', 'Forked Deer')
  await seedRecording(db, 't1')
  await db.lists.put(list)
  await db.list_items.bulkPut([item('i1', 't1', 0), item('i2', 't2', 1)])
}

const embedFrame = () => document.querySelector('iframe')

async function mount(
  path: string,
  frame: { width: number; height: number },
  seed: (db: CrosstuneDb) => Promise<unknown>,
  density?: Density,
) {
  const db = openTestDb()
  await seed(db)
  const engine = fakePlaybackEngine()
  const app = await renderApp({ path, db, frame, density, playbackEngine: engine })
  return { ...app, db, engine }
}

const player = () => page.getByRole('region', { name: PLAYER_REGION })
const box = (element: Element) => element.getBoundingClientRect()
const tunePage = () => page.getByRole('main', { name: TUNE })
const openRecording = () => player().getByRole('button', { name: OPEN_RECORDING(RECORDING_LABEL) })
const playControl = () =>
  tunePage().getByRole('button', { name: playName(RECORDING_LABEL), exact: true })

async function playRecording() {
  const control = playControl()
  await expect.element(control).toBeVisible()
  const opener = control.element()
  await control.click()
  await expect.element(player()).toBeVisible()
  return opener
}

it('floats the phone bar above the tab bar, with Play and Pause swapping', async () => {
  await mount('/catalog/t1', PHONE, async (db) => {
    await seedTune(db, 't1', 'Old Joe Clark')
    await seedRecording(db, 't1')
  })
  await playRecording()

  const tabs = page.getByRole('navigation', { name: TAB_BAR })
  await expect
    .poll(() => box(tabs.element()).top - box(player().element()).bottom)
    .toBeGreaterThanOrEqual(0)
  await player().getByRole('button', { name: PAUSE }).click()
  await expect.element(player().getByRole('button', { name: PLAY, exact: true })).toBeVisible()
  await player().getByRole('button', { name: PLAY, exact: true }).click()
  await expect.element(player().getByRole('button', { name: PAUSE })).toBeVisible()
})

it('docks inside the detail pane on wide, its time and scrubber following the engine', async () => {
  const { engine } = await mount('/catalog/t1', WIDE, async (db) => {
    await seedTune(db, 't1', 'Old Joe Clark')
    await seedRecording(db, 't1')
  })
  await playRecording()

  const detail = document.querySelector('[data-column="detail"]')!
  await expect
    .poll(() => {
      const dock = box(player().element())
      const pane = box(detail)
      return (
        dock.left >= pane.left &&
        dock.right <= pane.right &&
        dock.top >= pane.top &&
        dock.bottom <= pane.bottom
      )
    })
    .toBe(true)

  await expect.element(player().getByRole('button', { name: PAUSE })).toBeVisible()
  engine.seek(1500)
  const scrubber = player().getByRole('slider', { name: PROGRESS(RECORDING_LABEL) })
  await expect.poll(() => (scrubber.element() as HTMLInputElement).valueAsNumber).toBe(1500)
  await expect
    .element(player().getByRole('timer', { name: ELAPSED(formatDuration(1500)) }))
    .toBeVisible()
})

it('keeps the recording playing as the window crosses from phone to wide', async () => {
  const { engine } = await mount('/catalog/t1', PHONE, async (db) => {
    await seedTune(db, 't1', 'Old Joe Clark')
    await seedRecording(db, 't1')
  })
  const load = vi.spyOn(engine, 'load')
  const unload = vi.spyOn(engine, 'unload')
  await playRecording()
  await expect.element(player().getByRole('button', { name: PAUSE })).toBeVisible()
  engine.seek(1500)

  await page.viewport(WIDE.width, WIDE.height)
  await expect
    .element(player().getByRole('slider', { name: PROGRESS(RECORDING_LABEL) }))
    .toBeInTheDocument()
  // The dock now shows, so any reload the frame change caused has already happened.
  await expect.poll(() => load.mock.calls.length).toBe(1)
  await expect.poll(() => unload.mock.calls.length).toBe(0)
  await expect.poll(() => engine.getState()).toMatchObject({ playing: true, positionMs: 1500 })
})

const SHIFT_F10 = async () => {
  openRecording().element().focus()
  await userEvent.keyboard('{Shift>}{F10}{/Shift}')
}

/** Plays the seeded recording on the phone, then waits until the bar has risen into place
 * over the tab bar, so a finger lands on it. Returns the control that opened the player. */
async function playOnPhoneBar(density: Density) {
  const app = await mount(
    '/catalog/t1',
    PHONE,
    async (db) => {
      await seedTune(db, 't1', 'Old Joe Clark')
      await seedRecording(db, 't1')
    },
    density,
  )
  const opener = await playRecording()
  await expect.poll(() => app.engine.getState().playing).toBe(true)
  await expect
    .poll(() => {
      const at = box(openRecording().element())
      const hit = document.elementFromPoint(at.left + at.width / 2, at.top + at.height / 2)
      return hit !== null && openRecording().element().contains(hit)
    })
    .toBe(true)
  return { ...app, opener }
}

it.each([
  ['Shift+F10', 'pointer', SHIFT_F10],
  ['a right-click', 'pointer', () => openRecording().click({ button: 'right' })],
  ['a long press', 'touch', () => longPress(openRecording())],
] as const)(
  "Close Player in the phone bar's menu from %s ends playback",
  async (_, density, openMenu) => {
    const { engine } = await playOnPhoneBar(density)
    await openMenu()
    await page.getByRole('menuitem', { name: CLOSE_PLAYER }).click()
    await expect.element(player()).not.toBeInTheDocument()
    await expect.poll(() => engine.getState().playing).toBe(false)
  },
)

it.each([
  ['Shift+F10', 'pointer', SHIFT_F10],
  ['a long press', 'touch', () => longPress(openRecording())],
] as const)(
  "closes from the phone bar's menu opened by %s, and hands focus back to the control that opened it",
  async (_, density, openMenu) => {
    const { opener } = await playOnPhoneBar(density)
    await openMenu()
    await page.getByRole('menuitem', { name: CLOSE_PLAYER }).click()
    await expect.element(player()).not.toBeInTheDocument()
    await expect.poll(() => document.activeElement).toBe(opener)
  },
)

it('a screen reader on touch reaches Close Player on the phone bar, which ends playback', async () => {
  const { engine } = await playOnPhoneBar('touch')
  // A screen reader activates the control by a click with no pointer down before it.
  const close = player().getByRole('button', { name: CLOSE_PLAYER, exact: true })
  ;(close.element() as HTMLButtonElement).click()
  await expect.element(player()).not.toBeInTheDocument()
  await expect.poll(() => engine.getState().playing).toBe(false)
})

it('lets the last catalog row scroll fully above the bar', async () => {
  await mount('/catalog/t1', PHONE, async (db) => {
    await seedTune(db, 't1', 'Old Joe Clark')
    await seedRecording(db, 't1')
    for (let n = 10; n < 40; n++) await seedTune(db, `t${n}`, `Reel number ${n}`)
  })
  await playRecording()
  await tunePage().getByRole('link', { name: CATALOG.label }).click()

  const grid = page.getByRole('grid', { name: TUNE_LIST })
  await expect.element(grid).toBeVisible()
  const last = () => [...grid.element().querySelectorAll('[role="row"]')].at(-1)!
  await expect.poll(() => grid.element().querySelectorAll('[role="row"]').length).toBe(31)
  // Every scroller the row sits in, scrolled as far as it goes.
  for (let el = last().parentElement; el; el = el.parentElement) el.scrollTop = el.scrollHeight
  await expect.poll(() => box(last()).bottom <= box(player().element()).top + 0.5).toBe(true)
  await expect.poll(() => box(last()).bottom > 0).toBe(true)
})

it('grows an embed up out of the bar, at most 40% of the pane', async () => {
  await mount('/catalog/t1', PHONE_LANDSCAPE, seedLink)
  await playLink()

  await expect.poll(() => embedFrame()?.getBoundingClientRect().height ?? 0).toBeGreaterThan(0)
  await expect
    .poll(() => embedFrame()!.getBoundingClientRect().height)
    .toBeLessThanOrEqual(window.innerHeight * 0.4)
})

it('gives an embed its full height when the phone has room for it', async () => {
  await mount('/catalog/t1', PHONE, seedLink)
  await playLink()

  // Read once the cap is set, since the embed shows uncapped for the moment before.
  const capped = () => {
    const panel = document.querySelector<HTMLElement>('[data-embed]')
    return panel?.style.getPropertyValue('--embed-cap')
      ? embedFrame()!.getBoundingClientRect().height
      : 0
  }
  await expect.poll(capped).toBe(VIDEO_HEIGHT_PX)
})

it('caps an embed at 40% of the detail pane on wide', async () => {
  await mount('/catalog/t1', WIDE, seedLink)
  await playLink()

  const detail = document.querySelector('[data-column="detail"]')!
  await expect.poll(() => embedFrame()?.getBoundingClientRect().height ?? 0).toBeGreaterThan(0)
  await expect
    .poll(() => embedFrame()!.getBoundingClientRect().height)
    .toBeLessThanOrEqual(box(detail).height * 0.4)
})

it('keeps the same embed as the window crosses from phone to wide', async () => {
  await mount('/catalog/t1', PHONE, seedLink)
  await playLink()
  await expect.poll(embedFrame).not.toBeNull()
  const before = embedFrame()

  await page.viewport(WIDE.width, WIDE.height)
  const detail = () => document.querySelector('[data-column="detail"]')
  await expect.poll(() => !!detail()?.contains(player().element())).toBe(true)
  await expect.poll(embedFrame).toBe(before)
  // Still shown, now over the dock's room for it.
  await expect
    .poll(() => {
      const shown = box(before!)
      const room = box(document.querySelector('[data-embed-box]')!)
      return shown.height > 0 && shown.top === room.top && shown.left === room.left
    })
    .toBe(true)
})

it("Stop unloads a link's embed through frame and panel changes, and Play loads it again", async () => {
  const { db } = await mount('/catalog/t1', PHONE, seedLink)
  await playLink()
  await expect.poll(embedFrame).not.toBeNull()
  const room = document.querySelector('[data-embed-box]')!
  const roomHeight = box(room).height

  await player().getByRole('button', { name: STOP, exact: true }).click()
  await expect.poll(embedFrame).toBeNull()
  // The link stays loaded, its room held where the embed was.
  await expect.element(player().getByRole('button', { name: PLAY, exact: true })).toBeVisible()
  expect(box(room).height).toBe(roomHeight)

  await page.viewport(WIDE.width, WIDE.height)
  const detail = () => document.querySelector('[data-column="detail"]')
  await expect.poll(() => !!detail()?.contains(player().element())).toBe(true)
  await player().getByRole('button', { name: NOW_PLAYING, exact: true }).click()
  await expect.element(page.getByRole('complementary', { name: NOW_PLAYING })).toBeVisible()
  expect(embedFrame()).toBeNull()

  await player().getByRole('button', { name: PLAY, exact: true }).click()
  await expect.poll(() => embedFrame()?.src).toContain('autoplay=1')
  await expect.element(player().getByRole('button', { name: STOP, exact: true })).toBeVisible()
  await expect.poll(() => db.play_events.count()).toBe(2)
})

it('tints the catalog row of the tune that plays', async () => {
  await mount('/catalog/t1', WIDE, async (db) => {
    await seedTune(db, 't1', 'Old Joe Clark')
    await seedTune(db, 't2', 'Forked Deer')
    await seedRecording(db, 't1')
  })
  const rows = page.getByRole('grid', { name: TUNE_LIST })
  const row = (title: string) => rows.getByRole('row', { name: new RegExp(`^${title}`) })
  await expect.element(row('Old Joe Clark')).not.toHaveAttribute('data-playing')
  await playRecording()

  await expect.element(row('Old Joe Clark')).toHaveAttribute('data-playing')
  await expect.element(row('Forked Deer')).not.toHaveAttribute('data-playing')
})

it('shows no speed badge for a recording that plays as recorded', async () => {
  await mount('/catalog/t1', PHONE, async (db) => {
    await seedTune(db, 't1', 'Old Joe Clark')
    await seedRecording(db, 't1', { speed_percent: 90 })
  })
  await playRecording()
  await expect.element(player().getByRole('button', { name: PAUSE })).toBeVisible()
  expect(player().element().querySelector('[data-playback-badge]')).toBeNull()
})

it('sets a toast above the phone bar', async () => {
  await mount('/lists/l1', PHONE, seedList)
  const rows = page.getByRole('grid', { name: TUNE_LIST })
  await rows.getByRole('button', { name: playName('Old Joe Clark') }).click()
  await expect.element(player()).toBeVisible()

  const row = rows.getByRole('row', { name: /Forked Deer/ })
  await row.hover()
  await row.getByRole('button', { name: REMOVE }).click()
  const undo = page.getByRole('button', { name: UNDO })
  await expect.element(undo).toBeVisible()
  await expect
    .poll(() => box(undo.element().parentElement!).bottom <= box(player().element()).top)
    .toBe(true)
})

it('sets a toast above the floating tab bar when nothing plays', async () => {
  await mount('/lists/l1', PHONE, seedList)
  const rows = page.getByRole('grid', { name: TUNE_LIST })
  const row = rows.getByRole('row', { name: /Forked Deer/ })
  await row.hover()
  await row.getByRole('button', { name: REMOVE }).click()
  const undo = page.getByRole('button', { name: UNDO })
  await expect.element(undo).toBeVisible()
  const tabs = page.getByRole('navigation', { name: TAB_BAR })
  await expect
    .poll(() => box(undo.element().parentElement!).bottom <= box(tabs.element()).top)
    .toBe(true)
})

it('sets a toast at the bottom center of the detail pane on wide', async () => {
  await mount('/lists/l1', WIDE, seedList)
  const rows = page.getByRole('grid', { name: TUNE_LIST })
  await rows.getByRole('button', { name: playName('Old Joe Clark') }).click()
  await expect.element(player()).toBeVisible()

  const row = rows.getByRole('row', { name: /Forked Deer/ })
  await row.hover()
  await row.getByRole('button', { name: REMOVE }).click()
  const undo = page.getByRole('button', { name: UNDO })
  await expect.element(undo).toBeVisible()
  const detail = document.querySelector('[data-column="detail"]')!
  await expect
    .poll(() => {
      const toast = box(undo.element().parentElement!)
      const pane = box(detail)
      const center = (toast.left + toast.right) / 2
      return (
        Math.abs(center - (pane.left + pane.right) / 2) <= 1 &&
        toast.bottom <= box(player().element()).top
      )
    })
    .toBe(true)
})

it("tints a list row while any of its tune's recordings or links plays", async () => {
  await mount('/lists/l1/tunes/t1', WIDE, async (db) => {
    await seedList(db)
    await seedLink(db)
  })
  const rows = page.getByRole('grid', { name: TUNE_LIST })
  const row = (title: string) => rows.getByRole('row', { name: new RegExp(title) })
  await expect.element(row('Old Joe Clark')).not.toHaveAttribute('data-playing')
  // The link, though the row's own control would play the recording.
  await playLink()

  await expect.element(row('Old Joe Clark')).toHaveAttribute('data-playing')
  await expect.element(row('Forked Deer')).not.toHaveAttribute('data-playing')
})

/** Opens the Now Playing panel from the dock and presses the playing item's title in it. */
async function openTitleFromPanel() {
  await player().getByRole('button', { name: NOW_PLAYING, exact: true }).click()
  await page
    .getByRole('complementary', { name: NOW_PLAYING })
    .getByRole('link', { name: YOUTUBE_TITLE, exact: true })
    .click()
}

it("a link played on its own reaches its tune's page from the panel's title", async () => {
  const { router } = await mount('/catalog/t1', WIDE, seedLink)
  await playLink()
  const elsewhere = destination('recordings').root
  await act(() => router.navigate(elsewhere))
  await expect.poll(() => router.state.location.pathname).toBe(elsewhere)
  await openTitleFromPanel()
  await expect.poll(() => router.state.location.pathname).toBe('/catalog/t1')
})

it.each(['/recordings/t1', '/lists/l1/tunes/t1'])(
  "the panel's title on %s keeps the link's tune in that tab",
  async (shown) => {
    const { router } = await mount('/catalog/t1', WIDE, async (db) => {
      await seedLink(db)
      await seedList(db)
    })
    await playLink()
    await act(() => router.navigate(shown))
    await expect.poll(() => router.state.location.pathname).toBe(shown)
    await openTitleFromPanel()
    await expect.poll(() => router.state.historyAction).toBe('REPLACE')
    expect(router.state.location.pathname).toBe(shown)
  },
)
