import type { WalkthroughPageName } from '../../usage/events'

export const WALKTHROUGH_PAGES = [
  'opening',
  'keyAndTuning',
  'everything',
  'recording',
  'practice',
  'start',
] as const

export type WalkthroughPage = (typeof WALKTHROUGH_PAGES)[number]

/** Where the walkthrough stands. `movedBack` tells the page which way to animate. */
export type WalkthroughStep =
  { kind: 'welcome' } | { kind: 'page'; page: WalkthroughPage; movedBack: boolean }

const ANALYTICS_NAMES: Record<WalkthroughPage, WalkthroughPageName> = {
  opening: 'catalog',
  keyAndTuning: 'key_and_tuning',
  everything: 'tune',
  recording: 'recording',
  practice: 'practice',
  start: 'start',
}

/** Name a page the way analytics events do. */
export const analyticsName = (page: WalkthroughPage): WalkthroughPageName => ANALYTICS_NAMES[page]

/** Report whether a page offers Skip. The last page ends the walkthrough with its own button. */
export const showsSkip = (page: WalkthroughPage): boolean => page !== 'start'

/** Leave the welcome screen for the first page. Any other step stays as it is. */
export const endWelcome = (step: WalkthroughStep): WalkthroughStep =>
  step.kind === 'welcome' ? { kind: 'page', page: 'opening', movedBack: false } : step

/** Show `page`, moving back when it comes earlier than the current one. A no-op on the welcome screen. */
export function showPage(step: WalkthroughStep, page: WalkthroughPage): WalkthroughStep {
  if (step.kind === 'welcome') return step
  const movedBack = WALKTHROUGH_PAGES.indexOf(page) < WALKTHROUGH_PAGES.indexOf(step.page)
  return { kind: 'page', page, movedBack }
}

function stepBy(step: WalkthroughStep, offset: 1 | -1): WalkthroughStep {
  if (step.kind === 'welcome') return step
  const target = WALKTHROUGH_PAGES[WALKTHROUGH_PAGES.indexOf(step.page) + offset]
  return target === undefined ? step : showPage(step, target)
}

export const nextStep = (step: WalkthroughStep): WalkthroughStep => stepBy(step, 1)
export const previousStep = (step: WalkthroughStep): WalkthroughStep => stepBy(step, -1)
