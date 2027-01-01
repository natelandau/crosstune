import { act } from 'react'
import { page, userEvent } from 'vitest/browser'
import { expect, it } from 'vitest'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import type { AnalyticsClient } from '../../usage/client'
import { recordingAnalytics } from '../../usage/testing'
import { RECORD_LABEL } from '../../layout/tabs'
import { NEW_RECORDING } from '../capture/recordCopy'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalList, LocalListItem } from '../../db/types'
import { NOTHING_PLAYS, SHUFFLE, willPlayLabel } from './listPlayCopy'
import {
  NEXT_TUNE,
  NOTHING_LEFT,
  PLAYER_REGION,
  PREVIOUS_TUNE,
  REPEAT_LIST,
  REPEAT_OFF,
  REPEAT_TUNE,
} from '../player/playerCopy'
import { CLOSE_PLAYER, PAUSE, PLAY, STOP } from '../player/transportCopy'
import { NOW_PLAYING, OPEN_RECORDING_PAGE, QUEUE_PLACE } from '../player/fullPlayerCopy'
import { pauseName, playName } from '../recordings/recordingNames'
import { openTestDb } from '../../test/db'
import { fakeMediaForTest } from '../../test/fakeMedia'
import { FakeAudioElement, fakePlaybackEngine } from '../../test/providers'
import {
  entitlementRow,
  linkRow,
  oldestRecordings,
  recordingFile,
  recordingRow,
  tuneRow,
  userTuneRow,
} from '../../test/rows'
import { MORE_ACTIONS } from '../../ui/menuCopy'

import { renderApp } from '../../test/renderApp'
import { recordingPage } from '../../test/practice'
import { TUNE_LIST, SELECT_TUNES } from '../catalog/catalogCopy'

const PHONE = { width: 390, height: 844 }
// Wide enough for the Now Playing panel beside the full bar.
const WIDE = { width: 1600, height: 800 }
const AT = '2026-01-01T00:00:00.000Z'

const TITLES = { t1: 'Old Joe Clark', t2: 'Forked Deer', t3: "Soldier's Joy" } as const
type TuneId = keyof typeof TITLES

/** How each tune of Thursday jam plays: a recording this device holds, a recording only the server
 * holds, a link that only opens on its own site, a link the player embeds, or nothing at all. */
type Media = 'held' | 'server' | 'link' | 'embed' | 'none'

async function seed(db: CrosstuneDb, media: Record<TuneId, Media>) {
  const row = { created_at: AT, updated_at: AT, deleted_at: null, server_seq: 0 }
  const list: LocalList = { id: 'l1', ...row, name: 'Thursday jam', position: 0 }
  const ids = Object.keys(TITLES) as TuneId[]
  for (const [position, id] of ids.entries()) {
    await db.tunes.put(tuneRow(id, TITLES[id]))
    await db.user_tunes.put(userTuneRow(`u-${id}`, id))
    const item: LocalListItem = {
      id: `i-${id}`,
      ...row,
      list_id: 'l1',
      user_tune_id: `u-${id}`,
      position,
    }
    await db.list_items.put(item)
    const kind = media[id]
    if (kind === 'held' || kind === 'server') {
      await db.recordings.put(
        recordingRow(`r-${id}`, {
          tune_id: id,
          label: `${TITLES[id]} recording`,
          duration_ms: 3000,
          source_duration_ms: 3000,
        }),
      )
      if (kind === 'held') {
        await db.recording_files.put(
          recordingFile(`r-${id}`, {
            blob: new Blob(['x'], { type: 'audio/mp4' }),
            local_duration_ms: 3000,
          }),
        )
      }
    }
    if (kind === 'link') await db.recording_links.put(linkRow(`k-${id}`, id))
    if (kind === 'embed') {
      await db.recording_links.put(
        linkRow(`k-${id}`, id, {
          url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
          provider: 'youtube',
          provider_ref: 'dQw4w9WgXcQ',
        }),
      )
    }
  }
  await db.lists.put(list)
}

const ONE_LINK: Record<TuneId, Media> = { t1: 'held', t2: 'link', t3: 'held' }
const ALL_HELD: Record<TuneId, Media> = { t1: 'held', t2: 'held', t3: 'held' }
const ONE_EMBED: Record<TuneId, Media> = { t1: 'held', t2: 'embed', t3: 'held' }
const TWO_EMBEDS: Record<TuneId, Media> = { t1: 'embed', t2: 'embed', t3: 'held' }

async function mount(
  frame: { width: number; height: number },
  media: Record<TuneId, Media>,
  {
    download,
    analytics,
    before,
  }: {
    download?: () => Promise<Blob | null>
    analytics?: AnalyticsClient
    /** Changes the seeded rows before the app renders. */
    before?: (db: CrosstuneDb) => Promise<unknown>
  } = {},
) {
  const db = openTestDb()
  await seed(db, media)
  await before?.(db)
  const element = new FakeAudioElement()
  const engine = fakePlaybackEngine(element as unknown as HTMLAudioElement)
  const app = await renderApp({
    path: '/lists/l1',
    db,
    frame,
    playbackEngine: engine,
    sync: download ? { download } : undefined,
    wrap: analytics
      ? (tree) => <AnalyticsProvider client={analytics}>{tree}</AnalyticsProvider>
      : undefined,
  })
  /** The loaded tune plays to its end. */
  const endTune = () => element.dispatchEvent(new Event('ended'))
  return { ...app, db, engine, endTune }
}

const player = () => page.getByRole('region', { name: PLAYER_REGION })
const row = (id: TuneId, options: { includeHidden?: boolean } = {}) =>
  page
    .getByRole('grid', { name: TUNE_LIST, ...options })
    .getByRole('row', { name: new RegExp(TITLES[id]), ...options })
const playButton = () => page.getByRole('button', { name: PLAY, exact: true })
const shuffleButton = () => page.getByRole('button', { name: SHUFFLE, exact: true })

async function startList() {
  await expect.element(playButton()).toBeEnabled()
  await playButton().click()
  await expect.element(row('t1')).toHaveAttribute('data-playing')
}

it('offers Play and Shuffle over how many tunes will play', async () => {
  await mount(WIDE, ONE_LINK)
  await expect.element(playButton()).toBeEnabled()
  await expect.element(shuffleButton()).toBeEnabled()
  await expect.element(page.getByText(willPlayLabel(2, 3), { exact: true })).toBeVisible()
})

it('shows how many tunes will play as plain text, not a button', async () => {
  await mount(WIDE, ONE_LINK)
  const line = page.getByText(willPlayLabel(2, 3), { exact: true })
  await expect.element(line).toBeVisible()
  await expect
    .element(page.getByRole('button', { name: willPlayLabel(2, 3) }))
    .not.toBeInTheDocument()
  expect(line.element().closest('button, [role="button"]')).toBeNull()
})

/** A free plan whose first `count` places go to recordings outside the list. */
const freePlan = (count: number) => async (db: CrosstuneDb) => {
  await db.recordings.bulkPut(oldestRecordings(count))
  await db.entitlements.put(entitlementRow())
}

it("starts a free plan's list on the tunes whose recordings play", async () => {
  // r-t1 takes the fifth place, so r-t3 is the sixth.
  const { engine, endTune } = await mount(WIDE, ONE_LINK, { before: freePlan(4) })
  await expect.element(page.getByText(willPlayLabel(1, 3), { exact: true })).toBeVisible()
  await startList()
  await expect.poll(() => engine.getState().playing).toBe(true)
  const loads = engine.loads
  endTune()
  // The last playable tune stays loaded where it ended.
  await expect.poll(() => engine.getState().playing).toBe(false)
  await expect.element(row('t1')).toHaveAttribute('data-playing')
  expect(engine.loads).toBe(loads)
})

it('plays nothing when no recording of the list plays and says no tune can play', async () => {
  await mount(WIDE, ONE_LINK, { before: freePlan(5) })
  await expect.element(page.getByText(NOTHING_PLAYS, { exact: true })).toBeVisible()
  await expect.element(playButton()).not.toBeInTheDocument()
  await expect.element(page.getByRole('button', { name: NOTHING_PLAYS })).not.toBeInTheDocument()
})

it('counts the tune the list plays after its recording loses its place', async () => {
  const { db, engine } = await mount(PHONE, ONE_LINK, { before: freePlan(4) })
  await startList()
  await expect.poll(() => engine.getState().playing).toBe(true)
  await db.recordings.bulkPut(oldestRecordings())
  // Shuffle starts the list over, which would play nothing now.
  const listShuffle = page.getByRole('main').getByRole('button', { name: SHUFFLE, exact: true })
  await expect.element(listShuffle).toBeDisabled()
  await expect.element(page.getByText(willPlayLabel(1, 3), { exact: true })).toBeVisible()
  await expect.poll(() => engine.getState().playing).toBe(true)
})

/** Starts the list, moves it on to its third tune, and seeks into that tune. */
async function playThirdTune(engine: ReturnType<typeof fakePlaybackEngine>) {
  await startList()
  await expect.poll(() => engine.getState().playing).toBe(true)
  const firstLoads = engine.loads
  await row('t3')
    .getByRole('button', { name: playName(TITLES.t3) })
    .click()
  await expect.element(row('t3')).toHaveAttribute('data-playing')
  // The row marks the tune before its audio loads, and the load resets the position, so the
  // seek waits for it.
  await expect.poll(() => engine.loads).toBeGreaterThan(firstLoads)
  await expect.poll(() => engine.getState().playing).toBe(true)
  engine.seek(1500)
  await expect.poll(() => engine.getState().positionMs).toBe(1500)
  return engine.loads
}

/** The list still plays its third tune from where it was paused, with no reload. */
async function resumedThirdTune(engine: ReturnType<typeof fakePlaybackEngine>, loads: number) {
  await expect.poll(() => engine.getState()).toMatchObject({ playing: true, positionMs: 1500 })
  expect(engine.loads).toBe(loads)
  await expect.element(row('t3')).toHaveAttribute('data-playing')
  await expect.element(row('t1')).not.toHaveAttribute('data-playing')
}

it("pauses and resumes the playing list from the list's own Play", async () => {
  const { engine } = await mount(PHONE, ALL_HELD)
  const loads = await playThirdTune(engine)
  // The page, apart from the player bar's own Play and Pause.
  const listPage = () => page.getByRole('main')
  await listPage().getByRole('button', { name: PAUSE, exact: true }).click()
  await expect.poll(() => engine.getState().playing).toBe(false)
  await expect.element(row('t3')).toHaveAttribute('data-playing')
  await listPage().getByRole('button', { name: PLAY, exact: true }).click()
  await resumedThirdTune(engine, loads)
  await expect.element(listPage().getByRole('button', { name: PAUSE, exact: true })).toBeVisible()
})

it('pauses and resumes the playing tune from its play slot', async () => {
  const { engine } = await mount(WIDE, ALL_HELD)
  const loads = await playThirdTune(engine)
  const pause = row('t3').getByRole('button', { name: pauseName(TITLES.t3) })
  await expect.element(pause).toBeEnabled()
  await pause.click()
  await expect.poll(() => engine.getState().playing).toBe(false)
  const resume = row('t3').getByRole('button', { name: playName(TITLES.t3) })
  await expect.element(resume).toBeEnabled()
  await resume.click()
  await resumedThirdTune(engine, loads)
  // Still the queue, so its controls stay on the dock.
  await expect.element(player().getByRole('button', { name: NEXT_TUNE })).toBeVisible()
})

it('steps through the list from the dock', async () => {
  await mount(WIDE, ONE_LINK)
  await startList()
  const dock = player()
  await expect.element(dock.getByRole('button', { name: SHUFFLE })).toBeVisible()
  await expect.element(dock.getByRole('button', { name: PREVIOUS_TUNE })).toBeVisible()
  await expect.element(dock.getByRole('button', { name: REPEAT_OFF })).toBeVisible()
  await dock.getByRole('button', { name: NEXT_TUNE }).click()
  // The tune whose link only opens on its own site is not in the queue, so the next tune is the
  // third row.
  await expect.element(row('t3')).toHaveAttribute('data-playing')
  await expect.element(row('t1')).not.toHaveAttribute('data-playing')
})

it('plays a tune whose link the player embeds, and waits on it for Next Tune', async () => {
  const { engine, endTune } = await mount(WIDE, ONE_EMBED)
  await expect.element(page.getByText(willPlayLabel(3, 3), { exact: true })).toBeVisible()
  await startList()
  await expect.poll(() => engine.getState().playing).toBe(true)
  endTune()
  await expect.element(row('t2')).toHaveAttribute('data-playing')
  // An embed reports no end, so the list moves on from the link only with Next Tune.
  await player().getByRole('button', { name: NEXT_TUNE }).click()
  await expect.element(row('t3')).toHaveAttribute('data-playing')
})

it('holds Pause for the list and its tune in place, disabled, while a link plays in its embed', async () => {
  const { engine, endTune } = await mount(PHONE, ONE_EMBED)
  await startList()
  await expect.poll(() => engine.getState().playing).toBe(true)
  endTune()
  await expect.element(row('t2')).toHaveAttribute('data-playing')
  // While the link plays, only its embed's own controls pause it.
  const listPage = page.getByRole('main')
  await expect.element(listPage.getByRole('button', { name: SHUFFLE, exact: true })).toBeEnabled()
  await expect.element(listPage.getByRole('button', { name: PAUSE, exact: true })).toBeDisabled()
  await expect.element(row('t2').getByRole('button', { name: pauseName(TITLES.t2) })).toBeDisabled()
})

it('Stop on a link keeps the list in place, Play loads it again, and Next Tune plays the next link', async () => {
  await mount(PHONE, TWO_EMBEDS)
  await startList()
  const embedFrame = page.getByCss('iframe')
  await expect.element(embedFrame).toBeInTheDocument()
  const listPage = page.getByRole('main')
  const stop = () => player().getByRole('button', { name: STOP, exact: true }).click()
  const playsAgain = () =>
    expect.element(embedFrame).toHaveAttribute('src', expect.stringContaining('autoplay=1'))
  await stop()
  await expect.element(embedFrame).not.toBeInTheDocument()
  await expect.element(row('t1')).toHaveAttribute('data-playing')
  // The list's Play and the tune's own play each load the stopped link again, like the bar's.
  await listPage.getByRole('button', { name: PLAY, exact: true }).click()
  await playsAgain()
  await stop()
  await expect.element(embedFrame).not.toBeInTheDocument()
  await row('t1')
    .getByRole('button', { name: playName(TITLES.t1) })
    .click()
  await playsAgain()

  await player().getByRole('button', { name: NEXT_TUNE }).click()
  await expect.element(row('t2')).toHaveAttribute('data-playing')
  await expect.element(embedFrame).toHaveAttribute('src', expect.stringContaining('autoplay=1'))
  await expect.element(player().getByRole('button', { name: STOP, exact: true })).toBeVisible()
})

it.each([
  ['dock', WIDE],
  ['phone bar', PHONE],
])("disables the %s's Next Tune on the last tune with repeat off", async (_where, frame) => {
  const { engine } = await mount(frame, ALL_HELD)
  await playThirdTune(engine)
  const bar = player()
  await expect
    .element(bar.getByRole('button', { name: NEXT_TUNE }))
    .toHaveAttribute('aria-disabled', 'true')
  await expect
    .element(bar.getByRole('button', { name: PREVIOUS_TUNE }))
    .not.toHaveAttribute('aria-disabled')
  // A tap on it neither skips nor opens the full player.
  await bar.getByRole('button', { name: NEXT_TUNE }).click({ force: true })
  await expect.element(row('t3')).toHaveAttribute('data-playing')
  expect(page.getByRole('dialog').query()).toBeNull()
})

it('marks Shuffle pressed while the queue is shuffled', async () => {
  await mount(WIDE, ONE_LINK)
  await startList()
  const shuffle = player().getByRole('button', { name: SHUFFLE })
  await expect.element(shuffle).toHaveAttribute('aria-pressed', 'false')
  await shuffle.click()
  await expect.element(shuffle).toHaveAttribute('aria-pressed', 'true')
})

it('cycles Repeat through its modes', async () => {
  await mount(WIDE, ONE_LINK)
  await startList()
  const dock = player()
  await expect
    .element(dock.getByRole('button', { name: REPEAT_OFF }))
    .toHaveAttribute('aria-pressed', 'false')
  await dock.getByRole('button', { name: REPEAT_OFF }).click()
  await expect
    .element(dock.getByRole('button', { name: REPEAT_LIST }))
    .toHaveAttribute('aria-pressed', 'true')
  await dock.getByRole('button', { name: REPEAT_LIST }).click()
  await expect
    .element(dock.getByRole('button', { name: REPEAT_TUNE }))
    .toHaveAttribute('aria-pressed', 'true')
  await dock.getByRole('button', { name: REPEAT_TUNE }).click()
  await expect.element(dock.getByRole('button', { name: REPEAT_OFF })).toBeVisible()
})

it('shows where the list is, Previous Tune, and Next Tune on the phone bar', async () => {
  await mount(PHONE, ONE_LINK)
  await startList()
  const bar = player()
  // The queue commits before it loads its first tune, so the row's mark means the list is
  // live, and the bar's Pause means the bar has drawn for it.
  await expect.element(bar.getByRole('button', { name: PAUSE })).toBeVisible()
  // The tune whose link only opens on its own site is not in the queue.
  await expect.element(bar.getByText(QUEUE_PLACE('Thursday jam', 1, 2))).toBeVisible()
  await expect.element(bar.getByRole('button', { name: NEXT_TUNE })).toBeVisible()
  await expect.element(bar.getByRole('button', { name: PREVIOUS_TUNE })).toBeVisible()
  for (const name of [SHUFFLE, REPEAT_OFF]) {
    expect(bar.getByRole('button', { name }).query()).toBeNull()
  }
})

it('Open Recording ends the list, stops the sound, and opens the page with nothing playing', async () => {
  const analytics = recordingAnalytics()
  const { engine } = await mount(WIDE, ALL_HELD, { analytics })
  await startList()
  await expect.poll(() => engine.getState().playing).toBe(true)
  await player().getByRole('button', { name: NOW_PLAYING, exact: true }).click()
  await page
    .getByRole('complementary', { name: NOW_PLAYING })
    .getByRole('button', { name: OPEN_RECORDING_PAGE, exact: true })
    .click()

  await expect
    .element(recordingPage().getByRole('heading', { level: 1 }))
    .toHaveTextContent(recordingLabel('t1'))
  await expect.element(player()).not.toBeInTheDocument()
  await expect.poll(() => engine.getState().playing).toBe(false)
  await expect
    .poll(() => analytics.sends().filter((send) => send.name === 'playlist_ended'))
    .toEqual([
      {
        name: 'playlist_ended',
        props: { ended_by: 'closed', count_bucket: '1-9', list_id: 'l1' },
      },
    ])
})

it("opening another recording's page leaves the list playing", async () => {
  const { engine, router } = await mount(WIDE, ALL_HELD)
  await startList()
  await expect.poll(() => engine.getState().playing).toBe(true)

  await act(() => router.navigate('/lists/l1/tunes/t2/recordings/r-t2'))
  await expect
    .element(recordingPage().getByRole('heading', { level: 1 }))
    .toHaveTextContent(recordingLabel('t2'))
  await expect.element(player().getByRole('button', { name: NEXT_TUNE })).toBeVisible()
  expect(engine.getState().playing).toBe(true)
})

/** The list plays tune 1 while the page of tune 2's recording is open, then moves on onto it. */
async function listReachesOpenPage(
  options: { analytics?: AnalyticsClient; before?: (db: CrosstuneDb) => Promise<unknown> } = {},
) {
  const app = await mount(WIDE, ALL_HELD, options)
  await startList()
  await act(() => app.router.navigate('/lists/l1/tunes/t2/recordings/r-t2'))
  await expect
    .element(recordingPage().getByRole('heading', { level: 1 }))
    .toHaveTextContent(recordingLabel('t2'))
  app.endTune()
  await expect.element(player().getByText(recordingLabel('t2'), { exact: true })).toBeVisible()
  return app
}

it('a list reaching the recording of the open page keeps playing it, bar and all', async () => {
  const { engine } = await listReachesOpenPage()

  await expect.element(player().getByRole('button', { name: NEXT_TUNE })).toBeVisible()
  expect(engine.getState()).toMatchObject({ playing: true, speedPercent: 100 })
  for (const name of [SHUFFLE, PREVIOUS_TUNE, NEXT_TUNE, REPEAT_OFF]) {
    expect(recordingPage().getByRole('button', { name }).query()).toBeNull()
  }
})

it("the page's own controls end the list it was reached by and take the recording over", async () => {
  const analytics = recordingAnalytics()
  const { engine } = await listReachesOpenPage({
    analytics,
    before: (db) => db.recordings.update('r-t2', { speed_percent: 80 }),
  })

  await recordingPage().getByRole('button', { name: PAUSE, exact: true }).click()
  await recordingPage().getByRole('button', { name: PLAY, exact: true }).click()

  await expect.element(player()).not.toBeInTheDocument()
  await expect.poll(() => engine.getState().playing).toBe(true)
  await expect.poll(() => engine.getState().speedPercent).toBe(80)
  await expect
    .poll(() => analytics.sends().filter((send) => send.name === 'playlist_ended'))
    .toEqual([
      {
        name: 'playlist_ended',
        props: { ended_by: 'closed', count_bucket: '1-9', list_id: 'l1' },
      },
    ])
})

it('jumps to a tune whose play control is tapped while the list plays', async () => {
  await mount(WIDE, ALL_HELD)
  await startList()
  await row('t3')
    .getByRole('button', { name: playName(TITLES.t3) })
    .click()
  await expect.element(row('t3')).toHaveAttribute('data-playing')
  await expect.element(row('t1')).not.toHaveAttribute('data-playing')
  // Still the queue, so its controls stay on the dock.
  await expect.element(player().getByRole('button', { name: NEXT_TUNE })).toBeVisible()
})

it('plays a tapped tune alone when no list plays', async () => {
  await mount(WIDE, ALL_HELD)
  await row('t2')
    .getByRole('button', { name: playName(TITLES.t2) })
    .click()
  await expect.element(row('t2')).toHaveAttribute('data-playing')
  // The dock has drawn for the tune, so any list controls would be there by now.
  await expect.element(player().getByRole('button', { name: PAUSE })).toBeVisible()
  expect(player().getByRole('button', { name: NEXT_TUNE }).query()).toBeNull()
})

it('a single play from a list row is queue single with list_id', async () => {
  const analytics = recordingAnalytics()
  await mount(WIDE, ONE_LINK, {
    analytics,
    before: (db) =>
      db.recording_links.put(
        linkRow('k-t2', 't2', {
          url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
          provider: 'youtube',
          provider_ref: 'dQw4w9WgXcQ',
        }),
      ),
  })
  await row('t2')
    .getByRole('button', { name: playName(TITLES.t2) })
    .click()
  await expect.element(row('t2')).toHaveAttribute('data-playing')
  await player().getByRole('button', { name: CLOSE_PLAYER }).click()

  await expect
    .poll(() => analytics.sends())
    .toEqual([
      {
        name: 'playback_ended',
        props: {
          source: 'list',
          queue: 'single',
          trigger: 'chosen',
          kind: 'link',
          service: 'youtube',
          ended_by: 'closed',
          system_controlled: false,
          tune_id: 't2',
          link_id: 'k-t2',
          list_id: 'l1',
        },
      },
    ])
})

it('leaves out Play and Shuffle when nothing in the list can play', async () => {
  await mount(WIDE, { t1: 'none', t2: 'link', t3: 'none' })
  await expect.element(page.getByText(NOTHING_PLAYS, { exact: true })).toBeVisible()
  await expect.element(playButton()).not.toBeInTheDocument()
  await expect.element(shuffleButton()).not.toBeInTheDocument()
})

it('says nothing is left on the bar when no tune can be fetched after Play', async () => {
  await mount(WIDE, { t1: 'server', t2: 'server', t3: 'link' }, { download: async () => null })
  await expect.element(page.getByText(willPlayLabel(2, 3), { exact: true })).toBeVisible()
  await playButton().click()
  const bar = player()
  await expect.element(bar.getByText(NOTHING_LEFT)).toBeVisible()
  expect(bar.getByRole('button', { name: NEXT_TUNE }).query()).toBeNull()
  await bar.getByRole('button', { name: CLOSE_PLAYER }).click()
  await expect.element(bar).not.toBeInTheDocument()
})

it('hides the play row while selecting', async () => {
  await mount(WIDE, ONE_LINK)
  await expect.element(playButton()).toBeVisible()
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: SELECT_TUNES }).click()
  await expect.element(playButton()).not.toBeInTheDocument()
  await expect.element(shuffleButton()).not.toBeInTheDocument()
})

it('hides the play row for an empty list', async () => {
  const { db } = await mount(WIDE, ONE_LINK)
  await expect.element(playButton()).toBeVisible()
  await db.list_items.clear()
  await expect.element(playButton()).not.toBeInTheDocument()
})

it('clears what the stopped list said once a recording starts', async () => {
  fakeMediaForTest()
  await mount(WIDE, { t1: 'server', t2: 'server', t3: 'link' }, { download: async () => null })
  await expect.element(page.getByText(willPlayLabel(2, 3), { exact: true })).toBeVisible()
  await playButton().click()
  await expect.element(player().getByText(NOTHING_LEFT)).toBeVisible()
  await page.getByRole('button', { name: RECORD_LABEL }).click()
  await expect.element(page.getByRole('dialog', { name: NEW_RECORDING })).toBeVisible()
  // Behind the sheet too, so the bar never comes back saying it once the recording is done.
  await expect.element(page.getByText(NOTHING_LEFT)).not.toBeInTheDocument()
})

it('disables Play and Shuffle while a recording is under way', async () => {
  fakeMediaForTest()
  await mount(WIDE, ONE_LINK)
  await expect.element(playButton()).toBeEnabled()
  await page.getByRole('button', { name: RECORD_LABEL }).click()
  // The list sits inert behind the record sheet.
  const hidden = { exact: true, includeHidden: true }
  await expect.element(page.getByRole('button', { name: PLAY, ...hidden })).toBeDisabled()
  await expect.element(page.getByRole('button', { name: SHUFFLE, ...hidden })).toBeDisabled()
})

const recordingLabel = (id: TuneId) => `${TITLES[id]} recording`

it('Shift+N goes to the next tune and Shift+P back', async () => {
  await mount(WIDE, ALL_HELD)
  await startList()
  await userEvent.keyboard('{Shift>}N{/Shift}')
  await expect.element(row('t2')).toHaveAttribute('data-playing')
  await userEvent.keyboard('{Shift>}P{/Shift}')
  await expect.element(row('t1')).toHaveAttribute('data-playing')
})

it('Shift+N at the last tune with repeat off leaves the list playing', async () => {
  const { engine } = await mount(WIDE, ALL_HELD)
  await startList()
  await userEvent.keyboard('{Shift>}N{/Shift}')
  await userEvent.keyboard('{Shift>}N{/Shift}')
  await expect.element(row('t3')).toHaveAttribute('data-playing')
  await expect.poll(() => engine.getState().playing).toBe(true)
  await userEvent.keyboard('{Shift>}N{/Shift}')
  await expect.element(row('t3')).toHaveAttribute('data-playing')
  expect(engine.getState().playing).toBe(true)
})
