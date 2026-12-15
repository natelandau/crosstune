import { LOOPS_LABEL } from '../../ui/player/playerToolCopy'
import { act } from '@testing-library/react'
import { expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { STATUS_LABELS } from '../../constants'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalList, LocalListItem } from '../../db/types'
import type { Density } from '../../platform/density'
import { openTestDb } from '../../test/db'
import { seedLoop } from '../../test/recordings'
import { holdMotionClock } from '../../test/motionClock'
import { fakePlaybackEngine } from '../../test/providers'
import { recordingFile, recordingRow, linkRow, tuneRow, userTuneRow } from '../../test/rows'
import { renderApp } from '../../test/renderApp'
import { clickStill, elementStill, pollStill } from '../../test/stillPoll'
import { card, doneTips, frames, markTipsDone, stubPrimaryPointer, wait } from '../../test/tips'
import { FIRST_RUN_MOTION } from '../../theme/motion'
import { moveRowLabel } from '../../ui/reorder'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { TUNE_LIST } from '../catalog/catalogCopy'
import { PAUSE, PLAY } from '../player/transportCopy'
import { NEW_LOOP } from '../practice/practiceCopy'
import { PROPERTY_BUTTONS_LABEL } from '../tune/attributeCopy'
import { STATUS_HEADER } from '../tune/tuneFormCopy'
import { TUNE } from '../tune/tunePageCopy'
import { addLink, removeLink } from '../../commands/links'
import { FIRST_RECORDING_TITLE } from '../tune/tuneMediaCopy'
import { CLOSE_TIP } from '../../ui/TipCard'
import type { TipName } from '../../usage/events'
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

/**
 * Tunes t1 and t2, each with `count` links. The tune details tip, which a tune page offers first,
 * is already done, so the row tip takes the one place.
 */
async function seedLinks(count = LINK_TITLES.length) {
  markTipsDone(USER, ['tune_details'])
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

/** Sends the event a pasted link sends, which unlocks the row tip. */
const linkAdded = (analytics: ReturnType<typeof recordingAnalytics>, linkId = 'pasted') =>
  act(async () =>
    analytics.send('link_added', {
      service: 'other',
      via: 'paste',
      link_id: linkId,
      tune_id: 't1',
    }),
  )

// Found by its line: its title is the tune list's swipe tip's too.
function tipLine(name: TipName) {
  const { line } = tipCopy(name, 'touch')
  if (line === undefined) throw new Error(`Expected tip ${name} to have a line, found none`)
  return page.getByText(line, { exact: true })
}
const rowTip = () => tipLine('recording_actions')

it('shows the tune details tip under the property buttons and ends it with a status pick', async () => {
  const db = openTestDb()
  await db.tunes.put(tuneRow('t1', 'Old Joe Clark'))
  await db.user_tunes.put(userTuneRow('u-t1', 't1'))
  // Real time, since React Aria's menu runs on timers of its own.
  await mount('/catalog/t1', db, { frame: WIDE, stillClock: false })
  const buttons = tunePage().getByRole('group', { name: PROPERTY_BUTTONS_LABEL })
  await expect.element(card('tune_details')).toBeVisible()
  await expect.poll(() => stacked(buttons.element(), card('tune_details').element())).toBe(true)

  await buttons.getByRole('button', { name: new RegExp(`^${STATUS_HEADER}, `) }).click()
  await page.getByRole('menuitemradio', { name: STATUS_LABELS.learning }).click()
  await expect.element(card('tune_details')).not.toBeInTheDocument()
})

it.each<[TipInput, Density, boolean]>([
  ['touch', 'touch', true],
  // A mouse shows a row's actions on hover, so it needs no tip.
  ['mouse', 'pointer', false],
])(
  'once a link is added, shows the row tip under the rows for %s input: %s',
  async (input, density, shows) => {
    const { analytics } = await mount('/catalog/t1', await seedLinks(), { input, density })
    await elementStill(linkRowNamed(LINK_TITLES[1]!)).toBeInTheDocument()
    await linkAdded(analytics)
    await settle()
    await frames()
    if (!shows) {
      await elementStill(rowTip()).not.toBeInTheDocument()
      return
    }
    await elementStill(rowTip()).toBeInTheDocument()
    await pollStill(() =>
      stacked(linkRowNamed(LINK_TITLES[1]!).element(), rowTip().element()),
    ).toBe(true)
  },
)

it('keeps a closed row tip away once the last row is removed and another is added', async () => {
  const db = await seedLinks(1)
  // Real time, since the card's close button answers a real press.
  const { analytics } = await mount('/catalog/t1', db, {
    input: 'touch',
    density: 'touch',
    stillClock: false,
  })
  await expect.element(linkRowNamed(LINK_TITLES[0]!)).toBeInTheDocument()
  await linkAdded(analytics)
  await page.getByRole('button', { name: CLOSE_TIP }).click()
  await expect.element(rowTip()).not.toBeInTheDocument()

  await removeLink(db, 't1-link0')
  await expect.element(tunePage().getByText(FIRST_RECORDING_TITLE, { exact: true })).toBeVisible()
  const linkId = await addLink(db, 't1', { url: 'https://example.com/t1/again', provider: 'other' })
  await linkAdded(analytics, linkId)
  await expect.element(tunePage().getByRole('row')).toBeInTheDocument()
  // Past the time a tip waits for the page to settle, with room for its entrance.
  await new Promise((resolve) => setTimeout(resolve, FIRST_RUN_MOTION.settleDelayMs * 2))
  await expect.element(rowTip()).not.toBeInTheDocument()
})

it('ends the row tip when its only row is removed on another device, freeing the place for the next tip', async () => {
  const db = await seedLinks(1)
  const { analytics } = await mount('/catalog/t1', db, {
    input: 'touch',
    density: 'touch',
    frame: WIDE,
  })
  const link = linkRowNamed(LINK_TITLES[0]!)
  await elementStill(link).toBeInTheDocument()
  await linkAdded(analytics)
  await settle()
  await elementStill(rowTip()).toBeInTheDocument()

  // As a sync from another device does, with no event here, so the card goes as its tip ends.
  await removeLink(db, 't1-link0')
  // The start card cross-fades in over the rows.
  await elementStill(
    tunePage().getByText(FIRST_RECORDING_TITLE, { exact: true }),
  ).toBeInTheDocument()
  await frames()
  await elementStill(link).not.toBeInTheDocument()
  await elementStill(rowTip()).not.toBeInTheDocument()

  await act(async () =>
    analytics.send('tune_created', { source: 'catalog', fields_set: [], tune_id: 't3' }),
  )
  await elementStill(tipLine('tune_actions')).toBeInTheDocument()
})

it('ends the row tip for good when another tune replaces its page', async () => {
  const { analytics, router } = await mount('/catalog/t1', await seedLinks(), {
    input: 'touch',
    density: 'touch',
    frame: WIDE,
  })
  await elementStill(linkRowNamed(LINK_TITLES[0]!)).toBeInTheDocument()
  await linkAdded(analytics)
  await settle()
  await elementStill(rowTip()).toBeInTheDocument()

  // A real click, whose time passing only makes the tip's return more likely.
  await page
    .getByRole('grid', { name: TUNE_LIST })
    .getByRole('row')
    .filter({ has: page.getByText('Cluck Old Hen', { exact: true }) })
    .click()
  await pollStill(() => router.state.location.pathname).toBe('/catalog/t2')
  await elementStill(linkRowNamed(LINK_TITLES[0]!, 't2')).toBeVisible()
  await elementStill(rowTip()).not.toBeInTheDocument()
  await settle()
  await frames()
  await elementStill(rowTip()).not.toBeInTheDocument()
})

// Loops

/**
 * A tune with a minute-long recording this device holds, which the player has not loaded. With
 * `withLoop`, the recording has a loop, so the loops card can show.
 */
async function seedRecording({ withLoop = false }: { withLoop?: boolean } = {}) {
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
  if (withLoop) await seedLoop(db, 'r1', 30_000, 40_000)
  return db
}

const recordingPage = () => page.getByRole('main', { name: RECORDING })
const loopsTool = () => recordingPage().getByRole('button', { name: new RegExp(`^${LOOPS_LABEL}`) })
const newLoop = () => recordingPage().getByRole('button', { name: NEW_LOOP, exact: true })

/** The recording page in loop editing, paused, past the time a tip waits for. */
async function openLoops(input: TipInput, density: Density, { withLoop = false } = {}) {
  const mounted = await mount('/catalog/t1/recordings/r1', await seedRecording({ withLoop }), {
    input,
    density,
  })
  await elementStill(loopsTool()).toBeInTheDocument()
  clickStill(loopsTool())
  await elementStill(newLoop()).toBeInTheDocument()
  await settle()
  return mounted
}

it.each(INPUTS)(
  'shows the loops tip under the loop buttons once the recording plays, worded for a %s',
  async (input, density) => {
    await openLoops(input, density, { withLoop: true })
    await frames()
    await elementStill(card('loops', input)).not.toBeInTheDocument()

    clickStill(recordingPage().getByRole('button', { name: PLAY, exact: true }))
    await elementStill(card('loops', input)).toBeInTheDocument()
    await frames()
    await pollStill(() => stacked(newLoop().element(), card('loops', input).element())).toBe(true)
  },
)

it('holds the loops tip while Listen shows, then shows it in loop editing', async () => {
  const { analytics } = await mount(
    '/catalog/t1/recordings/r1',
    await seedRecording({ withLoop: true }),
  )
  await elementStill(loopsTool()).toBeInTheDocument()
  await pollStill(() => loopsTool().element().getAttribute('aria-pressed')).toBe('false')
  await settle()
  clickStill(recordingPage().getByRole('button', { name: PLAY, exact: true }))
  await elementStill(
    recordingPage().getByRole('button', { name: PAUSE, exact: true }),
  ).toBeInTheDocument()
  await wait(FIRST_RUN_MOTION.tipCardWaitMs)
  await frames()
  expect(analytics.sends().filter(({ name }) => name === 'tip_shown')).toEqual([])
  expect(doneTips(USER)).not.toContain('loops')

  clickStill(loopsTool())
  await elementStill(card('loops')).toBeInTheDocument()
  await pollStill(
    () => newLoop().element().closest(':has(> [data-testid="attention-ring"])') !== null,
  ).toBe(true)
  await pollStill(() => analytics.sends()).toContainEqual({
    name: 'tip_shown',
    props: { tip: 'loops' },
  })
})

it.each(INPUTS)(
  'with no loops, loop mode says how to make one over the waveform, worded for a %s',
  async (input, density) => {
    await openLoops(input, density)
    const howTo = () => recordingPage().getByText(tipCopy('loops', input).line!, { exact: true })
    await elementStill(howTo()).toBeInTheDocument()
    expect(howTo().element().closest('[data-waveform-slot]')).not.toBeNull()
    // A press on the line reaches the waveform under it.
    const box = howTo().element().getBoundingClientRect()
    const under = document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2)
    expect(under).not.toBeNull()
    expect(howTo().element().contains(under)).toBe(false)
    // The line says what the loops card would, so the card holds back while it shows.
    clickStill(recordingPage().getByRole('button', { name: PLAY, exact: true }))
    await elementStill(
      recordingPage().getByRole('button', { name: PAUSE, exact: true }),
    ).toBeInTheDocument()
    await wait(FIRST_RUN_MOTION.tipCardWaitMs)
    await frames()
    await elementStill(card('loops', input)).not.toBeInTheDocument()
    await elementStill(howTo()).toBeInTheDocument()

    clickStill(newLoop())
    await elementStill(howTo()).not.toBeInTheDocument()
  },
)

it('ends the loops tip once a loop is set', async () => {
  const { analytics } = await openLoops('mouse', 'pointer', { withLoop: true })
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
