import { page, userEvent, type Locator } from 'vitest/browser'
import { expect, it, vi } from 'vitest'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalList, LocalListItem } from '../../db/types'
import {
  ISOLATE_LABEL,
  LOOPS_LABEL,
  PITCH_LABEL,
  SPEED_LABEL,
} from '../../ui/player/playerToolCopy'
import { NEXT_TUNE, SKIP_BACK, SKIP_FORWARD } from '../../ui/player/Transport'
import { openTestDb } from '../../test/db'
import { recordingPage } from '../../test/practice'
import { fakePlaybackEngine, fakePlayer } from '../../test/providers'
import { fire, longPress, motionFrame, swipeLeft, swipeRight, tap } from '../../test/gestures'
import { LONG_PRESS_MS } from '../../ui/useLongPress'
import { renderApp } from '../../test/renderApp'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { linkRow, recordingFile, recordingRow, tuneRow, userTuneRow } from '../../test/rows'
import type { Player } from './usePlayer'
import { HIDE_PLAYER, OPEN_RECORDING_PAGE, QUEUE_PLACE, UP_NEXT } from './fullPlayerCopy'
import { NOTHING_LEFT, PLAYER_REGION, RETRY } from './playerCopy'
import { CLOSE_PLAYER, OPEN_RECORDING, PAUSE, PLAY, STOP } from './transportCopy'

const PHONE = { width: 390, height: 844 }
const AT = '2026-01-01T00:00:00.000Z'
const LIST_NAME = 'Thursday jam'
const FIRST = 'Old Joe Clark recording'
const YOUTUBE_TITLE = 'Old Joe Clark on YouTube'

/** Thursday jam: three tunes, each with a three-second recording this device holds. The first is
 * saved at 90%, which a play from the list leaves unused. */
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
        speed_percent: position === 0 ? 90 : 100,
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
    download,
    before,
    density,
  }: {
    player?: Player
    download?: () => Promise<Blob | null>
    /** Changes the seeded rows before the app renders. */
    before?: (db: CrosstuneDb) => Promise<unknown>
    density?: 'touch' | 'pointer'
  } = {},
) {
  const db = openTestDb()
  await seed(db)
  await before?.(db)
  const engine = fakePlaybackEngine()
  const analytics = recordingAnalytics()
  const app = await renderApp({
    path,
    db,
    frame: PHONE,
    density,
    playbackEngine: engine,
    player,
    sync: download ? { download } : undefined,
    wrap: (root) => <AnalyticsProvider client={analytics}>{root}</AnalyticsProvider>,
  })
  return { ...app, db, engine, analytics }
}

const bar = () => page.getByRole('region', { name: PLAYER_REGION })
const fullPlayer = (title: string) => page.getByRole('dialog', { name: title })

async function startList() {
  const play = page.getByRole('main').getByRole('button', { name: PLAY, exact: true })
  await expect.element(play).toBeEnabled()
  await play.click()
  await expect.element(bar()).toBeVisible()
}

async function openFullPlayer(title: string) {
  await bar()
    .getByRole('button', { name: OPEN_RECORDING(title) })
    .click()
  await expect.element(fullPlayer(title)).toBeVisible()
  return fullPlayer(title)
}

it('tapping the phone bar during a list opens the full player', async () => {
  const { router } = await mount('/lists/l1', seedList)
  await startList()

  const sheet = await openFullPlayer(FIRST)
  await expect
    .element(sheet.getByRole('link', { name: QUEUE_PLACE(LIST_NAME, 1, 3) }))
    .toBeVisible()
  await expect.element(sheet.getByRole('button', { name: NEXT_TUNE })).toBeEnabled()
  expect(router.state.location.pathname).toBe('/lists/l1')
})

it('tapping the bar after a recording page play opens the recording page', async () => {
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
  expect(page.getByRole('dialog').query()).toBeNull()
})

it("the full player's title opens the playing tune's page and lowers the sheet", async () => {
  const { router } = await mount('/lists/l1', seedList)
  await startList()

  const sheet = await openFullPlayer(FIRST)
  await sheet.getByRole('link', { name: FIRST, exact: true }).click()
  await expect.poll(() => router.state.location.pathname).toMatch(/\/t1$/)
  await expect.element(fullPlayer(FIRST)).not.toBeInTheDocument()
})

it('the full player shows no practice tools', async () => {
  await mount('/lists/l1', seedList)
  await startList()

  const sheet = await openFullPlayer(FIRST)
  await expect.element(sheet.getByRole('button', { name: NEXT_TUNE })).toBeVisible()
  for (const name of [SPEED_LABEL, PITCH_LABEL, ISOLATE_LABEL, LOOPS_LABEL]) {
    expect(sheet.getByRole('button', { name }).query()).toBeNull()
  }
  expect(sheet.element().querySelector('[data-playback-badge]')).toBeNull()
})

it('opening the full player keeps the same embed iframe', async () => {
  const { db } = await mount('/catalog/t9', seedLink)
  await page.getByRole('row', { name: new RegExp(YOUTUBE_TITLE) }).click()
  await expect.poll(() => document.querySelector('iframe')).not.toBeNull()
  const frame = document.querySelector('iframe')!
  const parent = frame.parentElement
  const src = frame.src

  const sheet = await openFullPlayer(YOUTUBE_TITLE)
  // The one frame now sits over the sheet, never moved into it, which would reload it.
  await expect
    .poll(() => {
      const shown = frame.getBoundingClientRect()
      const over = sheet.element().getBoundingClientRect()
      return shown.height > 0 && shown.top >= over.top && shown.bottom <= over.bottom
    })
    .toBe(true)
  expect(document.querySelectorAll('iframe')).toHaveLength(1)
  expect(frame.isConnected).toBe(true)
  expect(frame.parentElement).toBe(parent)
  expect(frame.src).toBe(src)
  expect(await db.play_events.count()).toBe(1)
})

it("a single link's full player keeps the bar's Stop, plays and stops its embed, with no skips", async () => {
  await mount('/catalog/t9', seedLink)
  await page.getByRole('row', { name: new RegExp(YOUTUBE_TITLE) }).click()
  await expect.poll(() => document.querySelector('iframe')).not.toBeNull()
  await bar().getByRole('button', { name: STOP, exact: true }).click()
  await expect.poll(() => document.querySelector('iframe')).toBeNull()

  const sheet = await openFullPlayer(YOUTUBE_TITLE)
  // An embed's place belongs to its service, so nothing here can skip through it.
  for (const skip of [SKIP_BACK, SKIP_FORWARD, NEXT_TUNE]) {
    expect(sheet.getByRole('button', { name: skip }).query()).toBeNull()
  }
  expect(document.querySelector('iframe')).toBeNull()

  await sheet.getByRole('button', { name: PLAY, exact: true }).click()
  await expect.poll(() => document.querySelector('iframe')?.src).toContain('autoplay=1')
  await sheet.getByRole('button', { name: STOP, exact: true }).click()
  await expect.poll(() => document.querySelector('iframe')).toBeNull()
})

it('Open Recording ends the list and opens the recording page with nothing playing', async () => {
  const { engine } = await mount('/lists/l1', seedList)
  await startList()
  await expect.poll(() => engine.getState().playing).toBe(true)

  const sheet = await openFullPlayer(FIRST)
  await sheet.getByRole('button', { name: OPEN_RECORDING_PAGE, exact: true }).click()
  await expect.element(recordingPage().getByRole('heading', { level: 1 })).toHaveTextContent(FIRST)
  await expect.element(fullPlayer(FIRST)).not.toBeInTheDocument()
  await expect.element(bar()).not.toBeInTheDocument()
  await expect.poll(() => engine.getState().playing).toBe(false)
})

it.each([
  ['the full player', () => fullPlayer(FIRST), true],
  ['the phone bar', bar, false],
] as const)(
  'Next Tune in %s keeps focus on Next Tune, on the last tune too',
  async (_, where, expand) => {
    await mount('/lists/l1', seedList)
    await startList()
    if (expand) await openFullPlayer(FIRST)
    await where().getByRole('button', { name: NEXT_TUNE }).click()
    for (const title of ['Forked Deer recording', "Soldier's Joy recording"]) {
      await expect
        .element(bar().getByRole('button', { name: OPEN_RECORDING(title) }))
        .toBeInTheDocument()
      const next = (expand ? fullPlayer(title) : bar()).getByRole('button', { name: NEXT_TUNE })
      await expect.poll(() => document.activeElement).toBe(next.element())
      await userEvent.keyboard('{Enter}')
    }
  },
)

/** Waits until a finger at the bar item's center lands on it, once the bar has risen into
 * place and nothing covers it. */
async function reachable(item: Locator) {
  // A slow runner can take longer than a poll's limit to show the bar at all.
  await expect.element(item).toBeInTheDocument()
  await expect
    .poll(() => {
      const box = item.element().getBoundingClientRect()
      const hit = document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2)
      return hit !== null && item.element().contains(hit)
    })
    .toBe(true)
}

it('a sideways swipe on the phone bar skips to the next tune and back', async () => {
  await mount('/lists/l1', seedList)
  await startList()
  const item = (title: string) => bar().getByRole('button', { name: OPEN_RECORDING(title) })
  await reachable(item(FIRST))
  await swipeLeft(item(FIRST), 80)
  await expect.element(item('Forked Deer recording')).toBeVisible()
  await swipeRight(item('Forked Deer recording'), 80)
  await expect.element(item(FIRST)).toBeVisible()
  // A swipe is not a tap: the full player stays down.
  expect(page.getByRole('dialog').query()).toBeNull()
})

/** Resolves at the next click on `locator`, such as the one React Aria presses on after a
 * touch lifts. */
function nextClick(locator: Locator): Promise<void> {
  return new Promise((resolve) =>
    locator.element().addEventListener('click', () => resolve(), { once: true }),
  )
}

/** Plays Old Joe Clark's one recording from its tune page, so the bar has nothing to skip to. */
async function playOneSource(density?: 'touch' | 'pointer') {
  const app = await mount('/catalog/t1', seedList, { density })
  await page.getByRole('main').getByRole('button', { name: PLAY, exact: true }).click()
  const item = bar().getByRole('button', { name: OPEN_RECORDING(FIRST) })
  await reachable(item)
  await expect.poll(() => app.engine.getState().playing).toBe(true)
  return { ...app, item }
}

it('a swipe on the phone bar with nothing to skip to leaves the item playing', async () => {
  const { engine, item } = await playOneSource()
  for (const swipe of [swipeLeft, swipeRight]) {
    const lifted = nextClick(item)
    await swipe(item, 80)
    await lifted
    expect(engine.getState().playing).toBe(true)
    // A swipe is not a tap: the full player stays down.
    expect(page.getByRole('dialog').query()).toBeNull()
  }
})

it('a tap on the phone bar right after a swipe opens the full player', async () => {
  const { item } = await playOneSource()
  const lifted = nextClick(item)
  await swipeLeft(item, 80)
  await lifted
  await tap(item)
  await expect.element(fullPlayer(FIRST)).toBeVisible()
})

it('a key press on the phone bar after a swipe opens the full player', async () => {
  const { item } = await playOneSource()
  // From Pause onto the item, so the swipe's lift presses nothing and the swipe stays pending.
  await swipeLeft(bar().getByRole('button', { name: PAUSE, exact: true }), 80, {
    liftUnderFinger: true,
  })
  item.element().focus()
  await userEvent.keyboard('{Enter}')
  await expect.element(fullPlayer(FIRST)).toBeVisible()
})

/** Plays Old Joe Clark's one recording, playing, with the bar's control `name` to hold. */
async function holdWhilePlaying(name: string) {
  const { engine } = await playOneSource('touch')
  return {
    target: bar().getByRole('button', { name, exact: true }),
    unchanged: () => expect(engine.getState().playing).toBe(true),
  }
}

/** Shows Old Joe Clark's recording in the bar, outside a queue, whose download fails, so the
 * bar offers Retry. A queue would move past it. */
async function holdRetry() {
  const download = vi.fn(async () => null)
  await mount('/lists/l1', seedList, {
    density: 'touch',
    player: fakePlayer({ item: { kind: 'recording', id: 'r-t1' } }),
    before: (db) => db.recording_files.delete('r-t1'),
    download,
  })
  const target = bar().getByRole('button', { name: RETRY, exact: true })
  await expect.element(target).toBeVisible()
  await reachable(target)
  return { target, unchanged: () => expect(download).toHaveBeenCalledOnce() }
}

it.each([
  ['its item', () => holdWhilePlaying(OPEN_RECORDING(FIRST))],
  ['Pause', () => holdWhilePlaying(PAUSE)],
  ['Retry', holdRetry],
])('a long press on the phone bar over %s opens its menu and nothing else', async (_, start) => {
  const { target, unchanged } = await start()
  const lifted = nextClick(target)
  await longPress(target)
  await lifted
  const close = page.getByRole('menuitem', { name: CLOSE_PLAYER })
  await expect.element(close).toBeVisible()
  // The press React Aria makes after the hold leaves focus in the sheet.
  await expect.poll(() => document.activeElement).toBe(close.element())
  // The menu's sheet is the one dialog: the full player stays down.
  expect(page.getByRole('dialog').elements()).toHaveLength(1)
  unchanged()
})

it('a press that follows a cancelled hold still opens the full player', async () => {
  const { item } = await playOneSource('touch')
  const element = item.element()
  if (!(element instanceof HTMLElement)) {
    throw new Error(`Expected the bar item to be an HTMLElement, got ${String(element)}`)
  }
  const at = element.getBoundingClientRect()
  const point = { x: at.left + at.width / 2, y: at.top + at.height / 2 }
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  try {
    fire(element, 'pointerdown', point, 'touch')
    vi.advanceTimersByTime(LONG_PRESS_MS)
  } finally {
    vi.useRealTimers()
  }
  fire(element, 'pointercancel', point, 'touch')
  // A press with no touch of its own, such as a screen reader's, is not the lift of the hold.
  element.click()
  await expect.element(fullPlayer(FIRST)).toBeVisible()
})

it('names the menu keys on the bar controls but not on the hidden Close Player', async () => {
  await playOneSource()
  await expect
    .element(bar().getByRole('button', { name: PAUSE, exact: true }))
    .toHaveAttribute('aria-keyshortcuts')
  const hidden = bar().getByRole('button', { name: CLOSE_PLAYER, includeHidden: true })
  await expect.element(hidden).not.toHaveAttribute('aria-keyshortcuts')
})

it('Shift+N moves to the next tune while the full player is open', async () => {
  await mount('/lists/l1', seedList)
  await startList()
  await openFullPlayer(FIRST)
  await userEvent.keyboard('{Shift>}N{/Shift}')
  await expect.element(fullPlayer('Forked Deer recording')).toBeVisible()
})

it("lowers the full player and focuses the bar's Close when the list stops", async () => {
  await mount('/lists/l1', seedList, {
    before: (db) => db.recording_files.bulkDelete(['r-t2', 'r-t3']),
    download: async () => null,
  })
  await startList()
  const sheet = await openFullPlayer(FIRST)
  await sheet.getByRole('button', { name: NEXT_TUNE }).click()
  await expect.element(bar().getByText(NOTHING_LEFT)).toBeVisible()
  await expect.element(page.getByRole('dialog')).not.toBeInTheDocument()
  await expect
    .poll(() => document.activeElement)
    .toBe(bar().getByRole('button', { name: CLOSE_PLAYER }).element())
})

it('Close Player in the full player ends the list like the bar does, and returns focus to the Play button that started it', async () => {
  const { engine, analytics } = await mount('/lists/l1', seedList)
  await startList()
  const sheet = await openFullPlayer(FIRST)
  await sheet.getByRole('button', { name: CLOSE_PLAYER, exact: true }).click()
  await expect.element(page.getByRole('dialog')).not.toBeInTheDocument()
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
  await expect
    .poll(() => document.activeElement)
    .toBe(page.getByRole('main').getByRole('button', { name: PLAY, exact: true }).element())
})

it('Hide Player lowers the sheet and keeps the list playing', async () => {
  const { engine } = await mount('/lists/l1', seedList)
  await startList()
  const sheet = await openFullPlayer(FIRST)
  await sheet.getByRole('button', { name: HIDE_PLAYER, exact: true }).click()
  await expect.element(page.getByRole('dialog')).not.toBeInTheDocument()
  await expect.element(bar()).toBeVisible()
  expect(engine.getState().playing).toBe(true)
})

it('the embed follows its box when content above it grows', async () => {
  await mount('/catalog/t9', seedLink)
  await page.getByRole('row', { name: new RegExp(YOUTUBE_TITLE) }).click()
  await expect.poll(() => document.querySelector('iframe')).not.toBeNull()
  const frame = document.querySelector('iframe')!
  const sheet = await openFullPlayer(YOUTUBE_TITLE)
  const box = sheet.element().querySelector('[data-embed-box]')!
  const settled = () =>
    Math.abs(frame.getBoundingClientRect().top - box.getBoundingClientRect().top) < 1
  await expect.poll(settled).toBe(true)
  // The sheet keeps its size, as the full-height phone sheet does, so only the box moves.
  const dialog = sheet.element()
  dialog.style.height = `${dialog.getBoundingClientRect().height}px`
  // Past the sheet's rise, so the host no longer follows the box frame by frame.
  await new Promise((resolve) => setTimeout(resolve, 1000))
  const before = box.getBoundingClientRect().top

  // The title wraps onto more lines, as when a font loads, and pushes the box down.
  const heading = sheet.getByRole('heading', { name: YOUTUBE_TITLE }).element()
  heading.firstChild!.textContent = `${YOUTUBE_TITLE} ${'and more words '.repeat(12)}`
  await expect.poll(() => box.getBoundingClientRect().top).toBeGreaterThan(before + 20)
  await expect.poll(settled).toBe(true)
})

it('the embed follows its box while the sheet is dragged', async () => {
  await mount('/catalog/t9', seedLink, { density: 'touch' })
  await page.getByRole('row', { name: new RegExp(YOUTUBE_TITLE) }).click()
  await expect.poll(() => document.querySelector('iframe')).not.toBeNull()
  const frame = document.querySelector('iframe')!
  const sheet = await openFullPlayer(YOUTUBE_TITLE)
  const box = sheet.element().querySelector('[data-embed-box]')!
  const offset = () => Math.abs(frame.getBoundingClientRect().top - box.getBoundingClientRect().top)
  await expect.poll(offset).toBeLessThan(1)
  // Past the sheet's rise, so only the drag can wake the host.
  await new Promise((resolve) => setTimeout(resolve, 1000))
  const before = box.getBoundingClientRect().top

  // The sheet's header, beside its buttons, which a drag starts from.
  const grabber = sheet.element().querySelector('header')!
  const start = grabber.getBoundingClientRect()
  const at = { x: start.left + start.width / 2, y: start.top + start.height / 2 }
  fire(grabber, 'pointerdown', at, 'touch')
  for (let step = 1; step <= 6; step++) {
    await motionFrame()
    fire(grabber, 'pointermove', { x: at.x, y: at.y + step * 25 }, 'touch')
  }
  // Held still mid-drag: the box has moved down with the sheet, and the frame with it.
  await expect.poll(() => box.getBoundingClientRect().top).toBeGreaterThan(before + 50)
  await expect.poll(offset).toBeLessThan(1)
  fire(grabber, 'pointerup', { x: at.x, y: at.y + 150 }, 'touch')
})

it('sends player_opened as the sheet opens, and up_next_opened as Up Next does', async () => {
  const { analytics } = await mount('/lists/l1', seedList)
  await startList()
  const sheet = await openFullPlayer(FIRST)
  await sheet.getByRole('button', { name: UP_NEXT, exact: true }).click()
  await expect
    .poll(() => analytics.sends().filter((send) => send.name.endsWith('_opened')))
    .toEqual([
      {
        name: 'player_opened',
        props: { presentation: 'sheet', queue: 'playlist', source: 'list' },
      },
      { name: 'up_next_opened', props: { queue: 'playlist' } },
    ])
})

it('sends recording_page_opened from the player for Open Recording', async () => {
  const { analytics } = await mount('/lists/l1', seedList)
  await startList()
  const sheet = await openFullPlayer(FIRST)
  await sheet.getByRole('button', { name: OPEN_RECORDING_PAGE, exact: true }).click()
  await expect
    .poll(() =>
      analytics
        .sends()
        .filter((send) => send.name === 'recording_page_opened')
        .map((send) => send.props),
    )
    .toEqual([expect.objectContaining({ recording_id: 'r-t1', source: 'player' })])
})
