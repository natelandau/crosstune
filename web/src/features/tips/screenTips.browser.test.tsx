import { act } from '@testing-library/react'
import { expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalList, LocalListItem } from '../../db/types'
import type { Density } from '../../platform/density'
import { openTestDb } from '../../test/db'
import { holdMotionClock } from '../../test/motionClock'
import { fakePlaybackEngine } from '../../test/providers'
import { recordingFile, recordingRow, linkRow, tuneRow, userTuneRow } from '../../test/rows'
import { renderApp } from '../../test/renderApp'
import { clickStill, elementStill, pollStill } from '../../test/stillPoll'
import { card, doneTips, frames, stubPrimaryPointer, wait } from '../../test/tips'
import { FIRST_RUN_MOTION } from '../../theme/motion'
import { moveRowLabel } from '../../ui/reorder'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { TUNE_LIST } from '../catalog/catalogCopy'
import { PAUSE, PLAY } from '../player/transportCopy'
import { LOOPS_LABEL, NEW_LOOP } from '../practice/practiceCopy'
import { TUNE } from '../tune/tunePageCopy'
import { removeLink } from '../../commands/links'
import { REMOVE_LINK } from '../tune/tuneMediaCopy'
import { RECORDING } from '../../text/format'
import { tipCopy, type TipInput } from './tipCopy'
import { TipProvider } from './TipProvider'

const PHONE = { width: 390, height: 844 }
const WIDE = { width: 1280, height: 800 }
const AT = '2026-01-01T00:00:00.000Z'

const INPUTS: [TipInput, Density][] = [
  ['mouse', 'pointer'],
  ['touch', 'touch'],
]

/**
 * The app at `path` with tips, for a person whose primary pointer is `input`. With `stillClock`,
 * timers and Motion move only when the test moves them, from the moment the app mounts.
 */
async function mount(
  path: string,
  db: CrosstuneDb,
  {
    input = 'mouse',
    density = 'pointer',
    frame = PHONE,
    stillClock = true,
  }: { input?: TipInput; density?: Density; frame?: typeof PHONE; stillClock?: boolean } = {},
) {
  stubPrimaryPointer(input)
  if (stillClock) {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    holdMotionClock()
  }
  const analytics = recordingAnalytics()
  const app = await renderApp({
    path,
    db,
    frame,
    density,
    playbackEngine: fakePlaybackEngine(),
    wrap: (child) => (
      <AnalyticsProvider client={analytics}>
        <TipProvider userId={USER}>{child}</TipProvider>
      </AnalyticsProvider>
    ),
  })
  return { analytics, router: app.router }
}

const USER = 'user_screen_tips'
const settle = () => wait(FIRST_RUN_MOTION.settleDelayMs)

/** Whether `above` ends at or before the top of `below` on screen. */
const stacked = (above: Element, below: Element) =>
  above.getBoundingClientRect().bottom <= below.getBoundingClientRect().top

// Lists

const LIST_TUNES = ["Soldier's Joy", 'Cluck Old Hen', 'Forked Deer']
const slug = (title: string) => title.toLowerCase().replace(/[^a-z]+/g, '-')

/** List l1 holding `titles` in order. */
async function seedList(titles: readonly string[]) {
  const db = openTestDb()
  await db.tunes.bulkPut(titles.map((title) => tuneRow(slug(title), title)))
  await db.user_tunes.bulkPut(titles.map((title) => userTuneRow(`u-${slug(title)}`, slug(title))))
  const list: LocalList = {
    id: 'l1',
    created_at: AT,
    updated_at: AT,
    deleted_at: null,
    server_seq: 0,
    name: 'Thursday jam',
    position: 0,
  }
  await db.lists.put(list)
  await db.list_items.bulkPut(
    titles.map((title, position): LocalListItem => ({
      id: `l1-${slug(title)}`,
      created_at: AT,
      updated_at: AT,
      deleted_at: null,
      server_seq: 0,
      list_id: 'l1',
      user_tune_id: `u-${slug(title)}`,
      position,
    })),
  )
  return db
}

const listGrid = () => page.getByRole('grid', { name: TUNE_LIST })
const listRow = (title: string) =>
  listGrid()
    .getByRole('row')
    .filter({ has: page.getByText(title, { exact: true }) })
const listTitles = () =>
  [...listGrid().element().querySelectorAll('[role="row"] [data-row-title]')].map(
    (title) => title.textContent,
  )
const tunesAdded = { list_id: 'l1', count_bucket: '1-9' } as const

it.each(INPUTS)(
  "shows the list order tip under a list's rows after tunes are added, worded for a %s",
  async (input, density) => {
    const { analytics } = await mount('/lists/l1', await seedList(LIST_TUNES), { input, density })
    await elementStill(listRow(LIST_TUNES[2]!)).toBeInTheDocument()
    await settle()
    await act(async () => analytics.send('tunes_added_to_list', tunesAdded))
    await elementStill(card('list_order', input)).toBeInTheDocument()
    await frames()
    await pollStill(() =>
      stacked(listRow(LIST_TUNES[2]!).element(), card('list_order', input).element()),
    ).toBe(true)
  },
)

it('keeps the list order tip away from a list of one tune', async () => {
  const { analytics } = await mount('/lists/l1', await seedList(LIST_TUNES.slice(0, 1)))
  await elementStill(listRow(LIST_TUNES[0]!)).toBeInTheDocument()
  await settle()
  await act(async () => analytics.send('tunes_added_to_list', tunesAdded))
  await settle()
  await frames()
  await elementStill(card('list_order')).not.toBeInTheDocument()
})

const NOTE_TITLE = tipCopy('list_order', 'mouse').title

it.each<[string, (target: string) => boolean]>([
  [
    'between the last row and the note',
    (target) =>
      target.startsWith(`Insert between ${LIST_TUNES[2]}`) && target.endsWith(` and ${NOTE_TITLE}`),
  ],
  ['after the note', (target) => target === `Insert after ${NOTE_TITLE}`],
])(
  'lands a keyboard drop %s as the last row, and the list order tip leaves',
  async (_, isTarget) => {
    // Real time, since React Aria's keyboard drag runs on timers of its own.
    const { analytics } = await mount('/lists/l1', await seedList(LIST_TUNES), {
      frame: WIDE,
      stillClock: false,
    })
    await act(async () => analytics.send('tunes_added_to_list', tunesAdded))
    await expect.element(card('list_order')).toBeVisible()

    const title = LIST_TUNES[0]!
    ;(listRow(title).element() as HTMLElement).focus()
    const move = page.getByRole('button', { name: moveRowLabel(title) })
    for (let step = 0; step < 4 && document.activeElement !== move.element(); step++) {
      const before = document.activeElement
      await userEvent.keyboard('{ArrowRight}')
      await expect.poll(() => document.activeElement).not.toBe(before)
    }
    await expect.element(move).toHaveFocus()
    const dropTarget = () => document.activeElement?.getAttribute('aria-label') ?? ''
    await userEvent.keyboard('{Enter}')
    await expect.poll(dropTarget).toMatch(/^Insert /)
    for (let step = 0; step < 8 && !isTarget(dropTarget()); step++) {
      const before = dropTarget()
      await userEvent.keyboard('{ArrowDown}')
      await expect.poll(dropTarget).not.toBe(before)
    }
    await expect.poll(() => isTarget(dropTarget())).toBe(true)
    await userEvent.keyboard('{Enter}')

    await expect.poll(listTitles).toEqual(['Cluck Old Hen', 'Forked Deer', "Soldier's Joy"])
    await expect
      .poll(() => analytics.sends())
      .toContainEqual({ name: 'list_reordered', props: { list_id: 'l1' } })
    await expect.element(card('list_order')).not.toBeInTheDocument()
  },
)

// Tune pages

const LINK_TITLES = ['On Bandcamp', 'On YouTube']

/** Tunes t1 and t2, each with `count` links. */
async function seedLinks(count = LINK_TITLES.length) {
  const db = openTestDb()
  for (const [id, title] of [
    ['t1', 'Old Joe Clark'],
    ['t2', 'Cluck Old Hen'],
  ] as const) {
    await db.tunes.put(tuneRow(id, title))
    await db.user_tunes.put(userTuneRow(`u-${id}`, id))
    for (const [position, linkTitle] of LINK_TITLES.slice(0, count).entries()) {
      await db.recording_links.put(
        linkRow(`${id}-link${position}`, id, {
          url: `https://example.com/${id}/${position}`,
          title: `${id} ${linkTitle}`,
          position,
        }),
      )
    }
  }
  return db
}

const tunePage = () => page.getByRole('main', { name: TUNE })
/** The link row of tune `tuneId` titled `title`. */
const linkRowNamed = (title: string, tuneId = 't1') =>
  tunePage()
    .getByRole('row')
    .filter({ has: page.getByText(`${tuneId} ${title}`, { exact: true }) })

it.each(INPUTS)(
  'shows the link options tip under the first link row, worded for a %s',
  async (input, density) => {
    await mount('/catalog/t1', await seedLinks(), { input, density })
    await elementStill(linkRowNamed(LINK_TITLES[0]!)).toBeInTheDocument()
    await settle()
    await elementStill(card('link_options', input)).toBeInTheDocument()
    await frames()
    await pollStill(() => {
      const tip = card('link_options', input).element()
      return (
        stacked(linkRowNamed(LINK_TITLES[0]!).element(), tip) &&
        stacked(tip, linkRowNamed(LINK_TITLES[1]!).element())
      )
    }).toBe(true)
  },
)

it.each<[string, (db: CrosstuneDb) => Promise<void>]>([
  [
    'from its menu',
    async () => {
      // Real clicks, whose time passing only makes the next tip more likely to show.
      await linkRowNamed(LINK_TITLES[0]!).click({ button: 'right' })
      await page.getByRole('menuitem', { name: REMOVE_LINK }).click()
    },
  ],
  // As a sync from another device does, with no event here, so the card goes as its tip ends.
  ['on another device', (db) => removeLink(db, 't1-link0')],
])(
  'ends the link options tip when its only link is removed %s, freeing the place for the next tip',
  async (_, remove) => {
    const db = await seedLinks(1)
    const { analytics } = await mount('/catalog/t1', db, { frame: WIDE })
    const link = linkRowNamed(LINK_TITLES[0]!)
    await elementStill(link).toBeInTheDocument()
    await settle()
    await elementStill(card('link_options')).toBeInTheDocument()

    await remove(db)
    await elementStill(link).not.toBeInTheDocument()
    await elementStill(card('link_options')).not.toBeInTheDocument()

    await act(async () =>
      analytics.send('tune_created', { source: 'catalog', fields_set: [], tune_id: 't3' }),
    )
    await elementStill(card('tune_actions')).toBeInTheDocument()
  },
)

it('ends the link options tip for good when another tune replaces its page', async () => {
  const { router } = await mount('/catalog/t1', await seedLinks(), { frame: WIDE })
  await elementStill(linkRowNamed(LINK_TITLES[0]!)).toBeInTheDocument()
  await settle()
  await elementStill(card('link_options')).toBeInTheDocument()

  // A real click, whose time passing only makes the tip's return more likely.
  await page
    .getByRole('grid', { name: TUNE_LIST })
    .getByRole('row')
    .filter({ has: page.getByText('Cluck Old Hen', { exact: true }) })
    .click()
  await pollStill(() => router.state.location.pathname).toBe('/catalog/t2')
  await elementStill(linkRowNamed(LINK_TITLES[0]!, 't2')).toBeVisible()
  await elementStill(card('link_options')).not.toBeInTheDocument()
  await settle()
  await frames()
  await elementStill(card('link_options')).not.toBeInTheDocument()
})

// Loops

/** A tune with a minute-long recording this device holds, which the player has not loaded. */
async function seedRecording() {
  const db = openTestDb()
  await db.tunes.put(tuneRow('t1', 'Old Joe Clark'))
  await db.user_tunes.put(userTuneRow('u-t1', 't1'))
  await db.recordings.put(
    recordingRow('r1', {
      tune_id: 't1',
      label: 'Fast recording',
      duration_ms: 60_000,
      source_duration_ms: 60_000,
    }),
  )
  await db.recording_files.put(
    recordingFile('r1', {
      blob: new Blob(['x'], { type: 'audio/mp4' }),
      local_duration_ms: 60_000,
    }),
  )
  return db
}

const recordingPage = () => page.getByRole('main', { name: RECORDING })
const newLoop = () => recordingPage().getByRole('button', { name: NEW_LOOP, exact: true })

/** The practice page on its Loops panel, paused, past the time a tip waits for. */
async function openLoops(input: TipInput, density: Density) {
  const mounted = await mount('/catalog/t1/recordings/r1', await seedRecording(), {
    input,
    density,
  })
  const loopsTab = recordingPage().getByRole('tab', { name: LOOPS_LABEL, exact: true })
  await elementStill(loopsTab).toBeInTheDocument()
  clickStill(loopsTab)
  await elementStill(newLoop()).toBeInTheDocument()
  await settle()
  return mounted
}

it.each(INPUTS)(
  'shows the loops tip under the loop buttons once the recording plays, worded for a %s',
  async (input, density) => {
    await openLoops(input, density)
    await frames()
    await elementStill(card('loops', input)).not.toBeInTheDocument()

    clickStill(recordingPage().getByRole('button', { name: PLAY, exact: true }))
    await elementStill(card('loops', input)).toBeInTheDocument()
    await frames()
    await pollStill(() => stacked(newLoop().element(), card('loops', input).element())).toBe(true)
  },
)

it('holds the loops tip while another mode panel shows, then shows it on Loops', async () => {
  const { analytics } = await mount('/catalog/t1/recordings/r1', await seedRecording())
  const loopsTab = recordingPage().getByRole('tab', { name: LOOPS_LABEL, exact: true })
  await elementStill(loopsTab).toBeInTheDocument()
  await pollStill(() => loopsTab.element().getAttribute('aria-selected')).toBe('false')
  await settle()
  clickStill(recordingPage().getByRole('button', { name: PLAY, exact: true }))
  await elementStill(
    recordingPage().getByRole('button', { name: PAUSE, exact: true }),
  ).toBeInTheDocument()
  await wait(FIRST_RUN_MOTION.tipCardWaitMs)
  await frames()
  expect(analytics.sends().filter(({ name }) => name === 'tip_shown')).toEqual([])
  expect(doneTips(USER)).not.toContain('loops')

  clickStill(loopsTab)
  await elementStill(card('loops')).toBeInTheDocument()
  await pollStill(
    () => newLoop().element().closest(':has(> [data-testid="attention-ring"])') !== null,
  ).toBe(true)
  await pollStill(() => analytics.sends()).toContainEqual({
    name: 'tip_shown',
    props: { tip: 'loops' },
  })
})

it('ends the loops tip once a loop is set', async () => {
  const { analytics } = await openLoops('mouse', 'pointer')
  clickStill(recordingPage().getByRole('button', { name: PLAY, exact: true }))
  await elementStill(card('loops')).toBeInTheDocument()

  clickStill(newLoop())
  await pollStill(() => analytics.sends()).toContainEqual({
    name: 'loop_set',
    props: { recording_id: 'r1' },
  })
  await frames()
  await elementStill(card('loops')).not.toBeInTheDocument()
})
