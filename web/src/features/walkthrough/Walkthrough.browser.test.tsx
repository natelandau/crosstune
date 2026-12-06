import { act, render } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { BackStackProvider } from '../../app/BackStackProvider'
import { AuthProvider } from '../../auth/AuthContext'
import type { BackAdapter } from '../../platform/backHandler'
import type { BackDecision } from '../../platform/backStack'
import { testSession } from '../../test/providers'
import { elementStill, pollStill } from '../../test/stillPoll'
import { emulateReducedMotion } from '../../test/reducedMotion'
import { holdMotionClock, motionFrames } from '../../test/motionClock'
import { WALKTHROUGH_STEP_TIMES_MS, WALKTHROUGH_MOTION } from '../../theme/motion'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { NewAccountProvider } from './NewAccountProvider'
import { WALKTHROUGH_ENTRY_MARK } from './browserBack'
import { settleHistoryAfterTest } from './browserBackForTest'
import {
  clearWalkthroughPending,
  isWalkthroughPending,
  markWalkthroughPending,
} from './pendingWalkthrough'
import { usePageStepsPassed } from './useStepsPassed'
import { Walkthrough } from './Walkthrough'
import { WalkthroughGate } from './WalkthroughGate'
import { WALKTHROUGH_PAGES } from './pages'
import {
  BACK,
  CONTINUE,
  HEADLINES,
  ILLUSTRATION_LABELS,
  pagePosition,
  SKIP,
  START,
  WALKTHROUGH_LABEL,
  WELCOME_HEADLINE,
} from './walkthroughCopy'

const USER = testSession.userId

/** A device back button, as Android's, that the test presses. */
function deviceBack() {
  let handler: ((canGoBack: boolean) => BackDecision) | null = null
  const adapter: BackAdapter = {
    onBack: (next) => {
      handler = next
      return () => {
        if (handler === next) handler = null
      }
    },
    historyBack: () => {},
    exit: () => {},
  }
  return {
    adapter,
    press: (): BackDecision => {
      if (!handler) throw new Error('No back handler is installed; expected BackStackProvider')
      return handler(false)
    },
  }
}

/**
 * Mounts the gate with the walkthrough pending, for a signed-in account that is not new, so the
 * catalog is never held. Each mount starts where a reload would.
 */
function renderGate({ reloadedWhileShowing = false }: { reloadedWhileShowing?: boolean } = {}) {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  const stateBefore = settleHistoryAfterTest()
  // A reload keeps the entry an earlier page load added, mark included.
  if (reloadedWhileShowing) {
    history.replaceState(
      { ...(history.state ?? {}), [WALKTHROUGH_ENTRY_MARK]: 'an earlier page load' },
      '',
    )
  }
  markWalkthroughPending(USER)
  const analytics = recordingAnalytics()
  const back = deviceBack()
  const tree = () => (
    <AnalyticsProvider client={analytics}>
      <AuthProvider value={{ ...testSession, createdAt: null }}>
        <BackStackProvider adapter={back.adapter}>
          <NewAccountProvider>
            <WalkthroughGate>
              <p>The catalog</p>
            </WalkthroughGate>
          </NewAccountProvider>
        </BackStackProvider>
      </AuthProvider>
    </AnalyticsProvider>
  )
  const mounted = render(tree())
  return {
    analytics,
    pressBack: back.press,
    stateBefore,
    unmount: () => mounted.unmount(),
    remount: () => render(tree()),
  }
}

const walkthrough = () => page.getByRole('dialog', { name: WALKTHROUGH_LABEL })
const heading = (name: string) => page.getByRole('heading', { name, level: 1 })
const button = (name: string) => page.getByRole('button', { name, exact: true })

const pageViews = (analytics: ReturnType<typeof recordingAnalytics>) =>
  analytics
    .sends()
    .filter((send) => send.name === 'walkthrough_page_viewed')
    .map((send) => send.props)

/** Waits out the welcome screen until page 1 has arrived and reported itself. */
async function pastWelcome(analytics: ReturnType<typeof recordingAnalytics>) {
  const earlier = pageViews(analytics)
  await elementStill(heading(WELCOME_HEADLINE)).toBeVisible()
  await act(async () => vi.advanceTimersByTime(WALKTHROUGH_MOTION.welcomeShowingMs))
  await expect.element(heading(WELCOME_HEADLINE)).not.toBeInTheDocument()
  await expect.poll(() => pageViews(analytics)).toEqual([...earlier, { page: 'catalog' }])
}

const STEP_TIMES_MS = WALKTHROUGH_STEP_TIMES_MS.keyAndTuning

/** Shows the step count the filters page has reached, as its drawing reads it. */
function StepsPassedProbe({ clock }: { clock: () => number }) {
  return <span data-testid="steps-passed">{usePageStepsPassed(STEP_TIMES_MS, clock)}</span>
}

/**
 * Mounts the walkthrough with a step-count probe on the filters page and a clock the test moves, then
 * holds Motion's clock once page 1 has arrived, so the test decides when a page arrives.
 */
async function renderWithStepsPassedProbe() {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  settleHistoryAfterTest()
  let now = 0
  const analytics = recordingAnalytics()
  render(
    <AnalyticsProvider client={analytics}>
      <Walkthrough
        userId={USER}
        clock={() => now}
        renderIllustration={(shown, clock) =>
          shown === 'keyAndTuning' ? <StepsPassedProbe clock={clock} /> : null
        }
      />
    </AnalyticsProvider>,
  )
  await pastWelcome(analytics)
  holdMotionClock()
  return {
    stepsPassed: () => page.getByTestId('steps-passed'),
    /** Moves the test's clock and the timers on by `ms`. */
    pass: (ms: number) =>
      act(() => {
        now += ms
        vi.advanceTimersByTime(ms)
      }),
    /** Runs Motion until a page's arrival has finished. */
    arrive: () =>
      // Async, since Motion reports a finished animation on a promise.
      act(async () => motionFrames(WALKTHROUGH_MOTION.arrival * 1000 + 100)),
  }
}

describe('Walkthrough', () => {
  it('holds the welcome screen, then shows page 1 with focus on Continue', async () => {
    renderGate()
    await elementStill(heading(WELCOME_HEADLINE)).toBeVisible()
    await act(async () => vi.advanceTimersByTime(WALKTHROUGH_MOTION.welcomeShowingMs - 1))
    await elementStill(button(CONTINUE)).not.toBeInTheDocument()
    await elementStill(heading(WELCOME_HEADLINE)).toBeVisible()
    await act(async () => vi.advanceTimersByTime(1))
    await expect.element(heading(HEADLINES.opening)).toBeVisible()
    await expect.element(button(CONTINUE)).toHaveFocus()
  })

  it('pages with Continue, the arrow keys, and the dots', async () => {
    const { analytics } = renderGate()
    await pastWelcome(analytics)
    await button(CONTINUE).click()
    await expect.element(heading(HEADLINES.keyAndTuning)).toHaveFocus()
    await userEvent.keyboard('{ArrowRight}')
    await expect.element(heading(HEADLINES.everything)).toHaveFocus()
    await userEvent.keyboard('{ArrowLeft}')
    await expect.element(heading(HEADLINES.keyAndTuning)).toHaveFocus()
    await button(pagePosition('start')).click()
    await expect.element(button(START)).toBeVisible()
    await expect.element(button(SKIP)).not.toBeInTheDocument()
  })

  it('ignores Escape below the desktop size', async () => {
    const { analytics } = renderGate()
    await pastWelcome(analytics)
    await button(CONTINUE).click()
    await expect.element(heading(HEADLINES.keyAndTuning)).toHaveFocus()
    await userEvent.keyboard('{Escape}')
    await expect.element(walkthrough()).toBeVisible()
    await expect.element(heading(HEADLINES.keyAndTuning)).toBeVisible()
    expect(isWalkthroughPending(USER)).toBe(true)
  })

  it.each([
    ['Skip', async () => button(SKIP).click()],
    ['the browser Back button', async () => history.back()],
    [
      'a device back',
      async (pressBack: () => BackDecision) =>
        expect(pressBack()).toMatchObject({ kind: 'entry', entry: { layer: 'overlay' } }),
    ],
  ])('%s closes it and reports the page', async (_name, leave) => {
    const { analytics, pressBack, stateBefore } = renderGate()
    await pastWelcome(analytics)
    await button(CONTINUE).click()
    await expect.element(heading(HEADLINES.keyAndTuning)).toHaveFocus()
    await leave(pressBack)
    await expect.element(walkthrough()).not.toBeInTheDocument()
    await expect.poll(() => history.state).toEqual(stateBefore)
    expect(isWalkthroughPending(USER)).toBe(false)
    expect(analytics.sends().filter((send) => send.name === 'walkthrough_skipped')).toEqual([
      { name: 'walkthrough_skipped', props: { page: 'key_and_tuning' } },
    ])
  })

  it('leaves the welcome screen and pages under reduced motion', async () => {
    await emulateReducedMotion()
    const { analytics } = renderGate()
    await pastWelcome(analytics)
    await expect.element(heading(HEADLINES.opening)).toBeVisible()
    await button(CONTINUE).click()
    await expect.element(heading(HEADLINES.keyAndTuning)).toHaveFocus()
  })

  it('pages with the arrow keys while the dialog itself has focus', async () => {
    const { analytics } = renderGate()
    await pastWelcome(analytics)
    ;(walkthrough().element() as HTMLElement).focus()
    await expect.element(walkthrough()).toHaveFocus()
    await userEvent.keyboard('{ArrowRight}')
    await expect.element(heading(HEADLINES.keyAndTuning)).toHaveFocus()
  })

  it('takes its history entry off when it closes without Start or Skip', async () => {
    const { analytics, stateBefore } = renderGate()
    await pastWelcome(analytics)
    act(() => clearWalkthroughPending(USER))
    await expect.element(walkthrough()).not.toBeInTheDocument()
    await expect.poll(() => history.state).toEqual(stateBefore)
    expect(analytics.sends().filter((send) => send.name === 'walkthrough_skipped')).toEqual([])
  })

  it.each([
    ['the browser Back button', async () => history.back(), [{ page: 'catalog' }]],
    [
      'Start',
      async () => {
        await button(pagePosition('start')).click()
        await button(START).click()
      },
      [],
    ],
  ])('after a reload, %s closes it and unmarks the entry', async (_name, leave, skips) => {
    const { analytics, stateBefore } = renderGate({ reloadedWhileShowing: true })
    await pastWelcome(analytics)
    await leave()
    await expect.element(walkthrough()).not.toBeInTheDocument()
    await expect.poll(() => history.state).toEqual(stateBefore)
    expect(
      analytics
        .sends()
        .filter((send) => send.name === 'walkthrough_skipped')
        .map((send) => send.props),
    ).toEqual(skips)
  })

  it('Start closes it and its history entry without reporting a skip', async () => {
    const { analytics, stateBefore } = renderGate()
    await pastWelcome(analytics)
    await button(pagePosition('start')).click()
    await expect.element(button(START)).toBeVisible()
    const sentBeforeStart = analytics.sends().length
    await button(START).click()
    await expect.element(walkthrough()).not.toBeInTheDocument()
    await expect.poll(() => history.state).toEqual(stateBefore)
    expect(isWalkthroughPending(USER)).toBe(false)
    expect(analytics.sends()).toHaveLength(sentBeforeStart)
  })

  it('reports each page it shows', async () => {
    const { analytics } = renderGate()
    await pastWelcome(analytics)
    await button(CONTINUE).click()
    await expect.element(heading(HEADLINES.keyAndTuning)).toHaveFocus()
    await userEvent.keyboard('{ArrowLeft}')
    await expect.element(heading(HEADLINES.opening)).toHaveFocus()
    await pollStill(() => pageViews(analytics)).toEqual([
      { page: 'catalog' },
      { page: 'key_and_tuning' },
      { page: 'catalog' },
    ])
  })

  it('restarts at the welcome screen after a reload while pending', async () => {
    const gate = renderGate()
    await pastWelcome(gate.analytics)
    await button(CONTINUE).click()
    await expect.element(heading(HEADLINES.keyAndTuning)).toHaveFocus()
    gate.unmount()

    const reloaded = gate.remount()
    await pastWelcome(gate.analytics)
    await button(pagePosition('start')).click()
    await button(START).click()
    await expect.element(walkthrough()).not.toBeInTheDocument()
    await expect.poll(() => history.state).toEqual(gate.stateBefore)
    reloaded.unmount()

    gate.remount()
    await expect.element(page.getByText('The catalog')).toBeVisible()
    await elementStill(walkthrough()).not.toBeInTheDocument()
  })

  it('labels each illustration with its screen reader text', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    settleHistoryAfterTest()
    const analytics = recordingAnalytics()
    render(
      <AnalyticsProvider client={analytics}>
        <Walkthrough userId={USER} renderIllustration={(shown) => <p>Drawing of {shown}</p>} />
      </AnalyticsProvider>,
    )
    await pastWelcome(analytics)
    const illustration = page.getByRole('img', { name: ILLUSTRATION_LABELS.opening })
    await expect.element(illustration).toBeVisible()
    await expect.element(illustration).toHaveTextContent('Drawing of opening')
  })

  it('starts the illustration steps when its page arrives, not when it mounts', async () => {
    const probe = await renderWithStepsPassedProbe()
    await button(CONTINUE).click()
    await elementStill(probe.stepsPassed()).toHaveTextContent('0')
    probe.pass(STEP_TIMES_MS[0])
    await elementStill(probe.stepsPassed()).toHaveTextContent('0')

    await probe.arrive()
    probe.pass(STEP_TIMES_MS[0])
    await elementStill(probe.stepsPassed()).toHaveTextContent('1')
  })

  it('restarts the steps of a page that comes back while it is leaving', async () => {
    const probe = await renderWithStepsPassedProbe()
    await button(CONTINUE).click()
    await probe.arrive()
    probe.pass(STEP_TIMES_MS[1])
    await elementStill(probe.stepsPassed()).toHaveTextContent('2')

    await userEvent.keyboard('{ArrowLeft}')
    // Partway through leaving, so coming back has an arrival to run.
    act(() => motionFrames((WALKTHROUGH_MOTION.departure * 1000) / 2))
    await userEvent.keyboard('{ArrowRight}')
    await elementStill(heading(HEADLINES.keyAndTuning)).toHaveFocus()
    // Back, but not yet arrived again.
    await elementStill(probe.stepsPassed()).toHaveTextContent('2')
    await probe.arrive()
    await elementStill(probe.stepsPassed()).toHaveTextContent('0')
    probe.pass(STEP_TIMES_MS[0])
    await elementStill(probe.stepsPassed()).toHaveTextContent('1')
  })
})

describe('Walkthrough on a desktop window', () => {
  beforeEach(() => page.viewport(1280, 800))
  afterEach(() => page.viewport(390, 844))

  it('shows the controls inside the dialog card on a desktop window', async () => {
    const { analytics } = renderGate()
    await pastWelcome(analytics)
    const dialog = walkthrough()
    await expect.element(dialog.getByRole('button', { name: SKIP, exact: true })).toBeVisible()
    await expect.element(dialog.getByRole('button', { name: CONTINUE, exact: true })).toBeVisible()
    for (const shown of WALKTHROUGH_PAGES) {
      await expect.element(dialog.getByRole('button', { name: pagePosition(shown) })).toBeVisible()
    }
    // The controls form one row under the page, so none sits above the illustration.
    const bottom = (name: string) => heading(name).element().getBoundingClientRect().bottom
    await expect
      .poll(() => button(SKIP).element().getBoundingClientRect().top)
      .toBeGreaterThan(bottom(HEADLINES.opening))
  })

  it('goes back a page with Back', async () => {
    const { analytics } = renderGate()
    await pastWelcome(analytics)
    await expect.element(button(BACK)).not.toBeInTheDocument()
    await button(CONTINUE).click()
    await expect.element(heading(HEADLINES.keyAndTuning)).toHaveFocus()
    await button(BACK).click()
    await expect.element(heading(HEADLINES.opening)).toHaveFocus()
    await pollStill(() => pageViews(analytics)).toEqual([
      { page: 'catalog' },
      { page: 'key_and_tuning' },
      { page: 'catalog' },
    ])
  })

  it.each([
    ['skips with Escape on page 3', 'everything', [{ page: 'tune' }]],
    ['starts with Escape on page 6', 'start', []],
  ] as const)('%s', async (_name, shown, skips) => {
    const { analytics, stateBefore } = renderGate()
    await pastWelcome(analytics)
    await button(pagePosition(shown)).click()
    await expect.element(heading(HEADLINES[shown])).toHaveFocus()
    await userEvent.keyboard('{Escape}')
    await expect.element(walkthrough()).not.toBeInTheDocument()
    await expect.poll(() => history.state).toEqual(stateBefore)
    expect(isWalkthroughPending(USER)).toBe(false)
    expect(
      analytics
        .sends()
        .filter((send) => send.name === 'walkthrough_skipped')
        .map((send) => send.props),
    ).toEqual(skips)
  })

  it('continues with Enter', async () => {
    const { analytics } = renderGate()
    await pastWelcome(analytics)
    ;(heading(HEADLINES.opening).element() as HTMLElement).focus()
    await expect.element(heading(HEADLINES.opening)).toHaveFocus()
    await userEvent.keyboard('{Enter}')
    await expect.element(heading(HEADLINES.keyAndTuning)).toHaveFocus()
  })

  it.each([
    ['the headline', () => heading(HEADLINES.everything), () => heading(HEADLINES.everything)],
    ['Continue', () => button(CONTINUE), () => button(CONTINUE)],
    ['a dot', () => button(pagePosition('everything')), () => button(CONTINUE)],
  ])(
    'keeps the page when the window crosses the desktop size with focus on %s',
    async (_name, focusedBefore, focusedAfter) => {
      const { analytics } = renderGate()
      await pastWelcome(analytics)
      await button(pagePosition('everything')).click()
      await expect.element(heading(HEADLINES.everything)).toHaveFocus()
      ;(focusedBefore().element() as HTMLElement).focus()
      await expect.element(focusedBefore()).toHaveFocus()
      await page.viewport(390, 844)
      await expect.element(button(BACK)).not.toBeInTheDocument()
      await expect.element(heading(HEADLINES.everything)).toBeVisible()
      await expect.element(focusedAfter()).toHaveFocus()
      await pollStill(() => pageViews(analytics)).toEqual([{ page: 'catalog' }, { page: 'tune' }])
    },
  )

  it.each([
    ['Back', () => button(BACK), 'keyAndTuning', 'key_and_tuning'],
    ['a dot', () => button(pagePosition('practice')), 'practice', 'practice'],
  ] as const)('moves one page with Enter on a focused %s', async (_name, control, shown, name) => {
    const { analytics } = renderGate()
    await pastWelcome(analytics)
    await button(pagePosition('everything')).click()
    await expect.element(heading(HEADLINES.everything)).toHaveFocus()
    ;(control().element() as HTMLElement).focus()
    await expect.element(control()).toHaveFocus()
    await userEvent.keyboard('{Enter}')
    await expect.element(heading(HEADLINES[shown])).toHaveFocus()
    await pollStill(() => pageViews(analytics)).toEqual([
      { page: 'catalog' },
      { page: 'tune' },
      { page: name },
    ])
  })
})
