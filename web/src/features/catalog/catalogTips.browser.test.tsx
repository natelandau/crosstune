import { act } from '@testing-library/react'
import { expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { createTune } from '../../commands/tunes'
import type { CrosstuneDb } from '../../db/schema'
import type { Density } from '../../platform/density'
import { openTestDb } from '../../test/db'
import { holdMotionClock } from '../../test/motionClock'
import { emulateReducedMotion } from '../../test/reducedMotion'
import { renderApp } from '../../test/renderApp'
import { clickStill, elementStill, pollStill } from '../../test/stillPoll'
import { card, doneTips, frames, stubPrimaryPointer, wait } from '../../test/tips'
import { trackViewTransitions } from '../../test/viewTransitions'
import { FIRST_RUN_MOTION } from '../../theme/motion'
import { filtersLabel } from '../../ui/filterCopy'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import type { TipInput } from '../tips/tipCopy'
import { TipProvider } from '../tips/TipProvider'
import { SHOW_ARCHIVED, TUNE_LIST } from './catalogCopy'

const PHONE = { width: 390, height: 844 }
const WIDE = { width: 1280, height: 800 }

const TITLES = ['Angeline the Baker', 'Cluck Old Hen', 'Forked Deer']

async function mount({
  input = 'mouse',
  density = 'pointer',
  frame = PHONE,
}: { input?: TipInput; density?: Density; frame?: typeof PHONE } = {}) {
  const db: CrosstuneDb = openTestDb()
  for (const title of TITLES) await createTune(db, { title }, { status: 'known' })
  stubPrimaryPointer(input)
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  holdMotionClock()
  const analytics = recordingAnalytics()
  const { router } = await renderApp({
    path: '/catalog',
    db,
    frame,
    density,
    wrap: (app) => (
      <AnalyticsProvider client={analytics}>
        <TipProvider userId={USER}>{app}</TipProvider>
      </AnalyticsProvider>
    ),
  })
  const list = page.getByRole('grid', { name: TUNE_LIST })
  await elementStill(list.getByRole('row').first()).toBeInTheDocument()
  await act(async () => vi.advanceTimersByTime(FIRST_RUN_MOTION.settleDelayMs))
  return { analytics, list, router }
}

const USER = 'user_catalog_tips'

const tuneRow = (title: string) =>
  page.getByRole('row').filter({ has: page.getByText(title, { exact: true }) })

/** How far, in px, the row's content is slid sideways from its rest. */
function rowOffset(title: string): number {
  const content = tuneRow(title).element().querySelector('[data-swipe] > :last-child')!
  return new DOMMatrix(getComputedStyle(content).transform).m41
}

it.each<[TipInput, Density]>([
  ['mouse', 'pointer'],
  ['touch', 'touch'],
])(
  'shows the tune actions tip under the first row after a tune is made, worded for a %s',
  async (input, density) => {
    const { analytics } = await mount({ input, density })
    await act(async () =>
      analytics.send('tune_created', { source: 'catalog', fields_set: [], tune_id: 't1' }),
    )
    await elementStill(card('tune_actions', input)).toBeInTheDocument()
    await frames()

    await pollStill(() => {
      const first = tuneRow(TITLES[0]!).element().getBoundingClientRect()
      const tip = card('tune_actions', input).element().getBoundingClientRect()
      const second = tuneRow(TITLES[1]!).element().getBoundingClientRect()
      return tip.top >= first.bottom && second.top >= tip.bottom
    }).toBe(true)
  },
)

it('holds the tune actions tip while a pushed tune page covers the list, then shows it on Back', async () => {
  const { analytics, list, router } = await mount({ input: 'touch', density: 'touch' })
  const listPane = list.element().closest<HTMLElement>('[data-column="list"]')!
  const transitions = trackViewTransitions()
  await act(async () => clickStill(list.getByRole('row').first()))
  await pollStill(() => listPane.hidden).toBe(true)
  // While the push's view transition still runs, which holds passive effects back.
  await act(async () =>
    analytics.send('tune_created', { source: 'catalog', fields_set: [], tune_id: 't1' }),
  )
  await transitions.finished()
  await wait(FIRST_RUN_MOTION.tipCardWaitMs)
  await frames()
  expect(analytics.sends().filter(({ name }) => name === 'tip_shown')).toEqual([])
  expect(doneTips(USER)).not.toContain('tune_actions')

  await act(async () => router.navigate(-1))
  await elementStill(card('tune_actions', 'touch')).toBeInTheDocument()
  await frames()
  await elementStill(card('tune_actions', 'touch')).toBeVisible()
  await pollStill(() => analytics.sends()).toContainEqual({
    name: 'tip_shown',
    props: { tip: 'tune_actions' },
  })
  await transitions.finished()
})

it('slides the first row open once on touch to show its actions, then back', async () => {
  const { analytics } = await mount({ input: 'touch', density: 'touch' })
  await act(async () =>
    analytics.send('tune_created', { source: 'catalog', fields_set: [], tune_id: 't1' }),
  )
  await elementStill(card('tune_actions', 'touch')).toBeInTheDocument()

  await wait(FIRST_RUN_MOTION.rowSlideDelayMs)
  await frames()
  await pollStill(() => rowOffset(TITLES[0]!)).toBeLessThan(0)
  await pollStill(() => rowOffset(TITLES[1]!)).toBe(0)

  await wait(FIRST_RUN_MOTION.rowSlideHoldMs)
  await frames()
  await pollStill(() => rowOffset(TITLES[0]!)).toBeCloseTo(0, 0)

  await wait(FIRST_RUN_MOTION.rowSlideDelayMs + FIRST_RUN_MOTION.rowSlideHoldMs)
  await frames()
  await pollStill(() => rowOffset(TITLES[0]!)).toBeCloseTo(0, 0)
})

it.each<[string, TipInput, boolean]>([
  ['under a mouse', 'mouse', false],
  ['on touch under reduced motion', 'touch', true],
])('leaves the rows in place %s', async (_, input, reducedMotion) => {
  if (reducedMotion) await emulateReducedMotion()
  const { analytics } = await mount({ input, density: 'touch' })
  await act(async () =>
    analytics.send('tune_created', { source: 'catalog', fields_set: [], tune_id: 't1' }),
  )
  await elementStill(card('tune_actions', input)).toBeInTheDocument()
  await wait(FIRST_RUN_MOTION.rowSlideDelayMs)
  await frames()
  await pollStill(() => rowOffset(TITLES[0]!)).toBe(0)
})

it.each([
  ['a phone', PHONE],
  ['a wide window', WIDE],
])('shows the archived tunes tip above the list and rings Filters on %s', async (_, frame) => {
  const { analytics, list } = await mount({ frame })
  await act(async () => analytics.send('tune_archived', { tune_id: 't1' }))
  await elementStill(card('archived_tunes')).toBeInTheDocument()
  await pollStill(
    () =>
      card('archived_tunes').element().compareDocumentPosition(list.element()) &
      Node.DOCUMENT_POSITION_FOLLOWING,
  ).toBeTruthy()

  const filters = page.getByRole('button', { name: filtersLabel(0), exact: true })
  const ring = page.getByTestId('attention-ring')
  await elementStill(ring).toBeInTheDocument()
  await pollStill(() => ring.element().parentElement!.contains(filters.element())).toBe(true)
})

it('ends the archived tunes tip when Show archived turns on', async () => {
  const { analytics } = await mount()
  await act(async () => analytics.send('tune_archived', { tune_id: 't1' }))
  await elementStill(card('archived_tunes')).toBeInTheDocument()

  await act(async () => clickStill(page.getByRole('button', { name: MORE_ACTIONS })))
  await act(async () => clickStill(page.getByRole('menuitemcheckbox', { name: SHOW_ARCHIVED })))
  await pollStill(() => analytics.sends()).toContainEqual({
    name: 'catalog_filtered',
    props: { filter: 'archived' },
  })
  await frames()
  await elementStill(card('archived_tunes')).not.toBeInTheDocument()
})
