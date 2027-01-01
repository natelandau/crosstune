import { expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalList, LocalListItem } from '../../db/types'
import { destination } from '../../layout/destinations'
import { openTestDb } from '../../test/db'
import { planSheet } from '../../test/planSheet'
import { fakePlaybackEngine, fakePlayer } from '../../test/providers'
import {
  entitlementRow,
  oldestRecordings,
  recordingFile,
  recordingRow,
  tuneRow,
  userTuneRow,
} from '../../test/rows'
import { renderApp } from '../../test/renderApp'
import { PHONE, recordingPage, WIDE } from '../../test/practice'
import { DELETE } from '../../ui/confirmCopy'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { SPLIT } from '../practice/splitCopy'
import { TRIM } from '../practice/trimCopy'
import type { Player } from '../player/usePlayer'
import { PLAY_FIRST_IN_LISTS } from '../tune/playSourceText'
import { EXPORT_THIS_RECORDING, LAPSED_PREMIUM_TITLE } from '../plan/planCopy'
import { openOn } from './recordingCopy'
import { DOWNLOAD, downloadName, GO_TO_TUNE, LOCKED, playName } from './recordingNames'

const RECORDINGS = destination('recordings')
const TUNE_PATH = '/catalog/t1'
const LIST_TUNE_PATH = '/lists/l1/tunes/t1'
const HELD = 'Fast version'
const REMOTE = 'Slow version'
const AT = '2025-03-04T12:00:00.000Z'

/** A tune in a list with a recording this device holds and one only the server holds. */
async function seed(db: CrosstuneDb) {
  await db.tunes.put(tuneRow('t1', 'Old Joe Clark'))
  await db.user_tunes.put(userTuneRow('u-t1', 't1'))
  await db.recordings.bulkPut([
    recordingRow('rA', { tune_id: 't1', label: HELD, position: 0, duration_ms: 60_000 }),
    recordingRow('rB', { tune_id: 't1', label: REMOTE, position: 1, duration_ms: 60_000 }),
  ])
  await db.recording_files.put(
    recordingFile('rA', {
      blob: new Blob(['x'], { type: 'audio/mp4' }),
      local_duration_ms: 60_000,
    }),
  )
  const list: LocalList = {
    id: 'l1',
    created_at: AT,
    updated_at: AT,
    deleted_at: null,
    server_seq: 0,
    name: 'Thursday jam',
    position: 0,
  }
  const item: LocalListItem = {
    id: 'l1-t1',
    created_at: AT,
    updated_at: AT,
    deleted_at: null,
    server_seq: 0,
    list_id: 'l1',
    user_tune_id: 'u-t1',
    position: 0,
  }
  await db.lists.put(list)
  await db.list_items.put(item)
}

async function mount(
  path: string,
  {
    frame = WIDE,
    player,
    lapsed = false,
    before,
  }: {
    frame?: { width: number; height: number }
    player?: Player
    lapsed?: boolean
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
  const analytics = recordingAnalytics()
  const download = vi.fn(async () => null)
  const app = await renderApp({
    path,
    db,
    frame,
    player,
    playbackEngine: fakePlaybackEngine(),
    sync: { download },
    wrap: (root) => <AnalyticsProvider client={analytics}>{root}</AnalyticsProvider>,
  })
  return { ...app, db, analytics, download }
}

type Mounted = Awaited<ReturnType<typeof mount>>

const row = (title: string) => page.getByRole('row', { name: new RegExp(`^${title}`) })
// On the title, since in a narrow column the row's hover actions reach its middle.
const tapRow = (title: string) => row(title).getByText(title, { exact: true }).click()
// The page's code loads on first visit, and the address changes only once it has loaded, so a
// test waits for the page before it reads the address.
const pageShown = () => expect.element(recordingPage()).toBeVisible()
const opened = (analytics: ReturnType<typeof recordingAnalytics>) =>
  analytics.sends().filter((send) => send.name === 'recording_page_opened')

it.each([
  ['the Recordings list', RECORDINGS.root, `${RECORDINGS.root}/recording/rA`, 'recordings'],
  ['the tune page', TUNE_PATH, `${TUNE_PATH}/recordings/rA`, 'tune'],
  ["a list's tune page", LIST_TUNE_PATH, `${LIST_TUNE_PATH}/recordings/rA`, 'tune'],
] as const)('a row tap opens the recording page from %s', async (_, path, to, source) => {
  const player = fakePlayer()
  const { router, analytics } = await mount(path, { player })
  await tapRow(HELD)
  await pageShown()
  await expect.poll(() => router.state.location.pathname).toBe(to)
  await expect
    .poll(() => opened(analytics).map((send) => send.props))
    .toEqual([expect.objectContaining({ recording_id: 'rA', source })])
  expect(player.play).not.toHaveBeenCalled()
})

it('the play glyph plays without opening the page', async () => {
  const player = fakePlayer()
  const { router } = await mount(TUNE_PATH, { player })
  await row(HELD)
    .getByRole('button', { name: playName(HELD), exact: true })
    .click()
  await expect
    .poll(() => vi.mocked(player.play).mock.calls[0]?.[0])
    .toEqual({ kind: 'recording', id: 'rA' })
  expect(router.state.location.pathname).toBe(TUNE_PATH)
  // The recording page loads on demand, so an open it started would still be pending here.
  expect(router.state.navigation.state).toBe('idle')
})

it('Enter on a focused row opens the recording page', async () => {
  const player = fakePlayer()
  const { router } = await mount(TUNE_PATH, { player })
  await expect.element(row(HELD)).toBeVisible()
  ;(row(HELD).element() as HTMLElement).focus()
  await expect.element(row(HELD)).toHaveFocus()
  await userEvent.keyboard('{Enter}')
  await pageShown()
  await expect.poll(() => router.state.location.pathname).toBe(`${TUNE_PATH}/recordings/rA`)
  expect(player.play).not.toHaveBeenCalled()
})

it.each([
  ['Enter', '{Enter}'],
  ['Space', ' '],
] as const)('%s on the focused play glyph plays without opening the page', async (_, key) => {
  const player = fakePlayer()
  const { router } = await mount(TUNE_PATH, { player })
  const slot = row(HELD).getByRole('button', { name: playName(HELD), exact: true })
  await expect.element(slot).toBeVisible()
  ;(slot.element() as HTMLElement).focus()
  await expect.element(slot).toHaveFocus()
  await userEvent.keyboard(key)
  await expect
    .poll(() => vi.mocked(player.play).mock.calls.map(([item]) => item))
    .toEqual([{ kind: 'recording', id: 'rA' }])
  expect(router.state.location.pathname).toBe(TUNE_PATH)
  expect(router.state.navigation.state).toBe('idle')
})

it('the download glyph downloads without opening the page', async () => {
  const { router, download } = await mount(TUNE_PATH)
  await row(REMOTE)
    .getByRole('button', { name: downloadName(REMOTE), exact: true })
    .click()
  await expect.poll(() => download.mock.calls).toEqual([['rB']])
  expect(router.state.location.pathname).toBe(TUNE_PATH)
  expect(router.state.navigation.state).toBe('idle')
})

it('the page menu holds Pin, Go to tune, Trim, Split, Download, and Delete, and pins the recording, then drops Pin', async () => {
  const { db } = await mount(`${TUNE_PATH}/recordings/rA`, { frame: PHONE })
  await page.getByRole('main').getByRole('button', { name: MORE_ACTIONS }).click()
  await expect.element(page.getByRole('menuitem', { name: DELETE })).toBeVisible()
  await expect
    .poll(() =>
      page
        .getByRole('menuitem')
        .elements()
        .map((item) => item.textContent),
    )
    .toEqual([PLAY_FIRST_IN_LISTS, GO_TO_TUNE, TRIM, SPLIT, DOWNLOAD, DELETE])
  await page.getByRole('menuitem', { name: PLAY_FIRST_IN_LISTS }).click()
  await expect.poll(async () => (await db.user_tunes.get('u-t1'))?.play_recording_id).toBe('rA')
  // The pinned recording offers no pin; another recording takes it instead.
  await page.getByRole('main').getByRole('button', { name: MORE_ACTIONS }).click()
  await expect.element(page.getByRole('menuitem', { name: DELETE })).toBeVisible()
  await expect
    .element(page.getByRole('menuitem', { name: PLAY_FIRST_IN_LISTS }))
    .not.toBeInTheDocument()
})

it('the page menu offers Open on the site an import came from', async () => {
  await mount(`${TUNE_PATH}/recordings/rA`, {
    frame: PHONE,
    before: (db) =>
      db.recordings.update('rA', {
        origin: 'slippery_hill',
        origin_url: 'https://www.slippery-hill.com/content/x',
      }),
  })
  await page.getByRole('main').getByRole('button', { name: MORE_ACTIONS }).click()
  await expect.element(page.getByRole('menuitem', { name: openOn('Slippery-Hill') })).toBeVisible()
})

it.each([
  [
    'its play glyph',
    (title: string) =>
      row(title)
        .getByRole('button', { name: playName(title), exact: true })
        .click(),
  ],
  ['a tap on the row', tapRow],
] as const)(
  "a lapsed account's row opens the Plan sheet from %s, not the page",
  async (_, press) => {
    const player = fakePlayer()
    // The Recordings list, since a lapsed tune page folds its recordings away.
    const { router } = await mount(RECORDINGS.root, { player, lapsed: true })
    await expect.element(row(HELD)).toHaveAttribute('data-dimmed')
    await press(HELD)
    await expect
      .element(planSheet().getByRole('heading', { name: LAPSED_PREMIUM_TITLE }))
      .toBeVisible()
    await expect
      .element(planSheet().getByRole('button', { name: EXPORT_THIS_RECORDING }))
      .toBeVisible()
    expect(player.play).not.toHaveBeenCalled()
    expect(router.state.location.pathname).toBe(RECORDINGS.root)
    expect(router.state.navigation.state).toBe('idle')
  },
)

it('only a locked row says Locked, downloaded or not', async () => {
  await mount(RECORDINGS.root, {
    player: fakePlayer({ item: { kind: 'recording', id: 'loaded' } }),
    lapsed: true,
    before: (db) => db.recordings.put(recordingRow('loaded', { label: 'Loaded version' })),
  })
  await expect.element(row(HELD)).toHaveAccessibleDescription(LOCKED)
  await expect.element(row(REMOTE)).toHaveAccessibleDescription(LOCKED)
  await expect.element(row('Loaded version')).not.toHaveAccessibleDescription()
  await expect.element(row('Oldest 5')).not.toHaveAccessibleDescription()
})

it.each([
  [
    'Download',
    async () => {
      await row(REMOTE)
        .getByRole('button', { name: downloadName(REMOTE), exact: true })
        .click()
    },
    ({ download }: Mounted) => expect.poll(() => download.mock.calls).toEqual([['rB']]),
  ],
  [
    'Delete',
    async () => {
      await row(HELD).click({ button: 'right' })
      await page.getByRole('menuitem', { name: DELETE }).click()
      await page.getByRole('alertdialog').getByRole('button', { name: DELETE }).click()
    },
    ({ db }: Mounted) =>
      expect.poll(async () => (await db.recordings.get('rA'))?.deleted_at).toBeTruthy(),
  ],
] as const)("a lapsed account's row %s runs with no Plan sheet", async (_, act, done) => {
  const mounted = await mount(RECORDINGS.root, { lapsed: true })
  await expect.element(row(HELD)).toBeVisible()
  await act()
  await done(mounted)
  await expect.element(planSheet()).not.toBeInTheDocument()
})
