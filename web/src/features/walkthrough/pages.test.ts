import { describe, expect, it } from 'vitest'

import {
  endWelcome,
  nextStep,
  previousStep,
  showPage,
  type WalkthroughPage,
  type WalkthroughStep,
} from './pages'

const welcome: WalkthroughStep = { kind: 'welcome' }
const onPage = (page: WalkthroughPage, movedBack = false): WalkthroughStep => ({
  kind: 'page',
  page,
  movedBack,
})

describe('walkthrough paging', () => {
  it.each([
    ['next on welcome stays', nextStep(welcome), welcome],
    ['endWelcome opens the first page', endWelcome(welcome), onPage('opening')],
    ['next moves forward', nextStep(onPage('opening')), onPage('keyAndTuning')],
    ['next stays on the last page', nextStep(onPage('start')), onPage('start')],
    ['previous moves back', previousStep(onPage('keyAndTuning')), onPage('opening', true)],
    ['previous stays on the first page', previousStep(onPage('opening')), onPage('opening')],
    ['showPage forward', showPage(onPage('opening'), 'practice'), onPage('practice')],
    ['showPage backward', showPage(onPage('start'), 'practice'), onPage('practice', true)],
  ])('%s', (_name, actual, expected) => {
    expect(actual).toEqual(expected)
  })
})
