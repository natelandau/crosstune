import { act } from '@testing-library/react'
import { useEffect, type ReactNode } from 'react'
import { expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { holdMotionClock } from '../../test/motionClock'
import { renderWithProviders } from '../../test/render'
import { clickStill, elementStill, pollStill } from '../../test/stillPoll'
import { card, frames, stubPrimaryPointer, wait } from '../../test/tips'
import { FIRST_RUN_MOTION } from '../../theme/motion'
import { FirstRunContext } from '../../ui/firstRunSignal'
import { ShownScope, useScopeShown } from '../../ui/ShownScope'
import { CLOSE_TIP } from '../../ui/TipCard'
import { AnalyticsProvider, useAnalytics } from '../../usage/AnalyticsProvider'
import type { TipName } from '../../usage/events'
import { recordingAnalytics } from '../../usage/testing'
import { ClaimedTip } from './ClaimedTip'
import { tipCopy } from './tipCopy'
import { TipProvider } from './TipProvider'
import { useTip } from './useTip'

const USER = 'user_tips'

/** A screen that offers one tip where it would sit. */
function StandIn({ name }: { name: TipName }) {
  return <ClaimedTip name={name} tip={useTip(name, { ready: true })} />
}

function setup() {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  holdMotionClock()
  const analytics = recordingAnalytics()
  const tree = (
    names: TipName[],
    { walkthroughOpen = false, screen }: { walkthroughOpen?: boolean; screen?: ReactNode } = {},
  ) => (
    <AnalyticsProvider client={analytics}>
      <FirstRunContext.Provider value={{ walkthroughOpen }}>
        <TipProvider userId={USER}>
          {screen}
          {names.map((name) => (
            <StandIn key={name} name={name} />
          ))}
        </TipProvider>
      </FirstRunContext.Provider>
    </AnalyticsProvider>
  )
  const tipSends = () =>
    analytics.sends().filter(({ name }) => name === 'tip_shown' || name === 'tip_closed')
  return { analytics, tree, tipSends }
}

// Headless Chromium's primary pointer is fine, so the mouse words show.
const settle = () => wait(FIRST_RUN_MOTION.settleDelayMs)
const finishExit = () => frames()

it('shows an unlocked tip once its screen has settled, and reports it shown', async () => {
  const { analytics, tree, tipSends } = setup()
  renderWithProviders(tree(['tune_actions']))
  await settle()
  await elementStill(card('tune_actions')).not.toBeInTheDocument()

  await act(async () =>
    analytics.send('tune_created', { source: 'catalog', fields_set: [], tune_id: 't1' }),
  )
  await elementStill(card('tune_actions')).toBeInTheDocument()
  await pollStill(tipSends).toEqual([{ name: 'tip_shown', props: { tip: 'tune_actions' } }])
})

it('announces a tip from a live region that was in the page before it showed, until it goes', async () => {
  const { tree } = setup()
  renderWithProviders(tree(['link_options']))
  const regionsBefore = [...document.querySelectorAll('[role="status"]')]
  await settle()
  const { title, line } = tipCopy('link_options', 'mouse')
  // The toast provider's empty region is a status too.
  const announced = page.getByRole('status').filter({ hasText: title })
  await elementStill(announced).toHaveTextContent(`${title} ${line}`)
  const region = announced.element()
  expect(regionsBefore).toContain(region)

  await act(async () => clickStill(page.getByRole('button', { name: CLOSE_TIP })))
  await finishExit()
  await pollStill(() => region.textContent).toBe('')
})

/** A screen that creates a tune as it mounts, sending the event from its mount effect. */
function CreatesTuneOnMount() {
  const analytics = useAnalytics()
  useEffect(() => {
    analytics.send('tune_created', { source: 'catalog', fields_set: [], tune_id: 't1' })
  }, [analytics])
  return null
}

it('hears an event a screen sends as it mounts', async () => {
  const { tree } = setup()
  renderWithProviders(tree(['tune_actions'], { screen: <CreatesTuneOnMount /> }))
  await settle()
  await elementStill(card('tune_actions')).toBeInTheDocument()
})

it('waits for the screen to settle before showing', async () => {
  const { tree } = setup()
  renderWithProviders(tree(['link_options']))
  await act(async () => vi.advanceTimersByTime(FIRST_RUN_MOTION.settleDelayMs - 1))
  await elementStill(card('link_options')).not.toBeInTheDocument()
  await act(async () => vi.advanceTimersByTime(1))
  await elementStill(card('link_options')).toBeInTheDocument()
})

it('never shows while the walkthrough is open, and shows after it closes', async () => {
  const { tree } = setup()
  const { rerender } = renderWithProviders(tree(['link_options'], { walkthroughOpen: true }))
  await act(async () => vi.advanceTimersByTime(5000))
  await elementStill(card('link_options')).not.toBeInTheDocument()

  rerender(tree(['link_options']))
  await settle()
  await elementStill(card('link_options')).toBeInTheDocument()
})

it('shows one tip at a time: the next enters once the first has closed and left', async () => {
  const { tree, tipSends } = setup()
  renderWithProviders(tree(['link_options', 'loops']))
  await settle()
  await elementStill(card('link_options')).toBeInTheDocument()
  await elementStill(card('loops')).not.toBeInTheDocument()

  await act(async () => clickStill(page.getByRole('button', { name: CLOSE_TIP })))
  await pollStill(tipSends).toContainEqual({
    name: 'tip_closed',
    props: { tip: 'link_options' },
  })
  await elementStill(card('loops')).not.toBeInTheDocument()

  await finishExit()
  await elementStill(card('link_options')).not.toBeInTheDocument()
  await elementStill(card('loops')).toBeInTheDocument()
})

it('archiving ends the tune actions tip, then shows the archived tunes tip after its exit', async () => {
  const { analytics, tree, tipSends } = setup()
  renderWithProviders(tree(['tune_actions', 'archived_tunes']))
  await settle()
  await act(async () =>
    analytics.send('tune_created', { source: 'catalog', fields_set: [], tune_id: 't1' }),
  )
  await elementStill(card('tune_actions')).toBeInTheDocument()

  await act(async () => analytics.send('tune_archived', { tune_id: 't1' }))
  await elementStill(card('archived_tunes')).not.toBeInTheDocument()
  await finishExit()
  await elementStill(card('tune_actions')).not.toBeInTheDocument()
  await elementStill(card('archived_tunes')).toBeInTheDocument()
  // Doing what a tip teaches is not closing it.
  await pollStill(() => tipSends().map(({ name }) => name)).toEqual(['tip_shown', 'tip_shown'])
})

it.each([
  ['closed', true],
  ['left by unmounting its screen', false],
])('never shows a tip again once it is %s', async (_case, closes) => {
  const { tree } = setup()
  const { rerender } = renderWithProviders(tree(['link_options']))
  await settle()
  await elementStill(card('link_options')).toBeInTheDocument()
  if (closes) {
    await act(async () => clickStill(page.getByRole('button', { name: CLOSE_TIP })))
    await finishExit()
  }

  rerender(tree([]))
  await elementStill(card('link_options')).not.toBeInTheDocument()
  rerender(tree(['link_options']))
  await settle()
  await finishExit()
  await elementStill(card('link_options')).not.toBeInTheDocument()
})

it('frees the slot at once when the screen showing a tip unmounts', async () => {
  const { tree } = setup()
  const { rerender } = renderWithProviders(tree(['link_options', 'loops']))
  await settle()
  await elementStill(card('link_options')).toBeInTheDocument()

  rerender(tree(['loops']))
  await elementStill(card('loops')).toBeInTheDocument()
})

it('frees the slot at once when the scope showing a tip hides, with no exit to wait for', async () => {
  const { tree } = setup()
  const hiding = (shown: boolean) =>
    tree(['loops'], {
      screen: (
        <ShownScope shown={shown}>
          <StandIn name="link_options" />
        </ShownScope>
      ),
    })
  const { rerender } = renderWithProviders(hiding(true))
  await settle()
  await elementStill(card('link_options')).toBeInTheDocument()

  rerender(hiding(false))
  await elementStill(card('loops')).toBeInTheDocument()
})

/** A screen whose tip is ready but that never draws its card. */
function WithoutCard({ name }: { name: TipName }) {
  useTip(name, { ready: true })
  return null
}

it('gives the slot to the next tip when a granted tip draws no card, without using it up', async () => {
  const { tree, tipSends } = setup()
  renderWithProviders(tree(['loops'], { screen: <WithoutCard name="link_options" /> }))
  await settle()
  await elementStill(card('loops')).not.toBeInTheDocument()

  await act(async () => vi.advanceTimersByTime(FIRST_RUN_MOTION.tipCardWaitMs))
  await elementStill(card('loops')).toBeInTheDocument()
  await pollStill(tipSends).toEqual([{ name: 'tip_shown', props: { tip: 'loops' } }])
  await pollStill(() => localStorage.getItem(`crosstune.tips.${USER}`)).not.toContain(
    'link_options',
  )
})

it('words a tip for touch when the primary pointer is a finger', async () => {
  const { tree } = setup()
  stubPrimaryPointer('touch')
  renderWithProviders(tree(['link_options']))
  await settle()
  await elementStill(
    page.getByText(tipCopy('link_options', 'touch').line, { exact: true }),
  ).toBeInTheDocument()
})

/** One copy of a screen's tip that draws its card only while its scope is on screen. */
function ScopedCopy({ name }: { name: TipName }) {
  const tip = useTip(name, { ready: true })
  return useScopeShown() ? <ClaimedTip name={name} tip={tip} /> : null
}

it('keeps a tip offered while another copy of it still offers', async () => {
  const { tree } = setup()
  const copies = (secondShown: boolean) =>
    tree([], {
      screen: (
        <>
          <StandIn name="loops" />
          <ScopedCopy name="link_options" />
          <ShownScope shown={secondShown}>
            <ScopedCopy name="link_options" />
          </ShownScope>
        </>
      ),
    })
  const { rerender } = renderWithProviders(copies(true))
  await settle()
  await elementStill(card('loops')).toBeInTheDocument()

  rerender(copies(false))
  await act(async () => clickStill(page.getByRole('button', { name: CLOSE_TIP })))
  await finishExit()
  await elementStill(card('link_options')).toBeInTheDocument()
})

it('keeps a tip on screen when a hidden copy of it mounts', async () => {
  const { tree } = setup()
  const copies = (withHidden: boolean) =>
    tree(['loops'], {
      screen: (
        <>
          <ScopedCopy name="link_options" />
          {withHidden && (
            <ShownScope shown={false}>
              <ScopedCopy name="link_options" />
            </ShownScope>
          )}
        </>
      ),
    })
  const { rerender } = renderWithProviders(copies(false))
  await settle()
  await elementStill(card('link_options')).toBeInTheDocument()

  rerender(copies(true))
  await elementStill(card('link_options')).toBeInTheDocument()
  await elementStill(card('loops')).not.toBeInTheDocument()
})

it.each([
  ['hides', true],
  ['unmounts', false],
])(
  'keeps a tip on screen when one of two copies that offered it %s',
  async (_case, staysMounted) => {
    const { tree } = setup()
    const copies = (secondShown: boolean) =>
      tree(['loops'], {
        screen: (
          <>
            <ScopedCopy name="link_options" />
            {(secondShown || staysMounted) && (
              <ShownScope shown={secondShown}>
                <ScopedCopy name="link_options" />
              </ShownScope>
            )}
          </>
        ),
      })
    const { rerender } = renderWithProviders(copies(true))
    await settle()
    await elementStill(card('link_options').first()).toBeInTheDocument()

    rerender(copies(false))
    await finishExit()
    await elementStill(card('link_options')).toBeInTheDocument()
    await elementStill(card('loops')).not.toBeInTheDocument()
  },
)
