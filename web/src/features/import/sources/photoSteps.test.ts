import { describe, expect, it } from 'vitest'
import type { ReadAllowance } from '../../../api/types'
import { photoSteps, type PhotoState, type PhotoSteps } from './photoSteps'
import type { AIReadResult } from './readWithAI'
import type { PageImage, PhotoPage } from './usePhotoPages'

const FREE: ReadAllowance = {
  used: 0,
  limit: 3,
  photo_pages_this_month: 0,
  photo_pages_per_month: null,
  month_resets_on: null,
}
const PREMIUM: ReadAllowance = {
  used: 12,
  limit: null,
  photo_pages_this_month: 0,
  photo_pages_per_month: 100,
  month_resets_on: '2027-01-01',
}

const IMAGE: PageImage = { blob: new Blob(), width: 1, height: 1, url: '', previewUrl: '' }

const TUNES: AIReadResult = {
  kind: 'ok',
  tunes: [
    {
      title: 'Lost Girl',
      key: null,
      modes: [],
      tuning: null,
      status: null,
      genre: null,
      tune_type: null,
      learned_from_names: [],
      performer: null,
      url: null,
      hard_to_read: false,
      position: null,
      not_imported: [],
    },
  ],
}
const NO_TUNES: AIReadResult = { kind: 'ok', tunes: [] }
const FAILED: AIReadResult = { kind: 'failed' }
const UNUSABLE: AIReadResult = { kind: 'unusable' }
const DAY_LIMIT: AIReadResult = { kind: 'limit', limit: 'day' }

/** Photos with these results, in their order. Null is a page that was not sent. */
function stateOf(
  results: readonly (AIReadResult | null)[],
  changes: Partial<PhotoState> = {},
): PhotoState {
  return {
    pages: results.map((_, id): PhotoPage => ({ id, image: IMAGE })),
    results: new Map(results.flatMap((result, id) => (result ? [[id, result] as const] : []))),
    underWay: new Set(),
    allowance: FREE,
    block: null,
    online: true,
    reviewedPages: null,
    ...changes,
  }
}

describe('photoSteps', () => {
  it.each<[string, PhotoState, Pick<PhotoSteps, 'next' | 'uses'>]>([
    ['no photos', stateOf([]), { next: null, uses: 0 }],
    [
      'a photo that is not ready',
      stateOf([null], { pages: [{ id: 0, image: null }] }),
      { next: null, uses: 1 },
    ],
    ['new photos', stateOf([null, null]), { next: 'send', uses: 2 }],
    ['a new photo beside one that was read', stateOf([TUNES, null]), { next: 'send', uses: 1 }],
    ['photos that were all read', stateOf([TUNES, TUNES]), { next: 'review', uses: 0 }],
    ['a photo that failed', stateOf([TUNES, FAILED]), { next: 'send', uses: 1 }],
    ['a photo with no usable answer', stateOf([UNUSABLE]), { next: 'show_reads', uses: 0 }],
    ['such a photo beside tunes', stateOf([TUNES, UNUSABLE]), { next: 'show_reads', uses: 0 }],
    [
      'such a photo beside tunes, with the review ahead',
      stateOf([TUNES, UNUSABLE], { reviewedPages: new Set([0]) }),
      { next: 'review', uses: 0 },
    ],
    ['such a photo beside a new one', stateOf([UNUSABLE, null]), { next: 'send', uses: 1 }],
    [
      'a photo that failed, with the review ahead',
      stateOf([TUNES, FAILED], { reviewedPages: new Set([0]) }),
      { next: 'review', uses: 0 },
    ],
    [
      'a photo that a limit stopped, with the review ahead',
      stateOf([TUNES, DAY_LIMIT], { reviewedPages: new Set([0]) }),
      { next: 'send', uses: 1 },
    ],
    ['the free limit and no tunes', stateOf([null], { block: 'free' }), { next: null, uses: 1 }],
    [
      'the free limit and tunes that were read',
      stateOf([TUNES, null], { block: 'free' }),
      { next: 'review', uses: 1 },
    ],
    ['the month limit and no tunes', stateOf([null], { block: 'month' }), { next: null, uses: 1 }],
    [
      'the day limit and tunes that were read',
      stateOf([TUNES, DAY_LIMIT], { block: 'day' }),
      { next: 'review', uses: 1 },
    ],
    [
      'the day limit and no tunes',
      stateOf([DAY_LIMIT, null], { block: 'day' }),
      { next: 'show_reads', uses: 2 },
    ],
    [
      'reading that is off and no tunes',
      stateOf([null], { block: 'unavailable' }),
      { next: 'show_reads', uses: 1 },
    ],
    [
      'photos that were all read and gave no tunes',
      stateOf([NO_TUNES]),
      { next: 'show_reads', uses: 0 },
    ],
    [
      'tunes that were read and a new photo, offline',
      stateOf([TUNES, null], { online: false }),
      { next: 'review', uses: 1 },
    ],
    ['new photos offline', stateOf([null], { online: false }), { next: 'say_offline', uses: 1 }],
    [
      'photos that were all read, offline',
      stateOf([TUNES], { online: false }),
      { next: 'review', uses: 0 },
    ],
  ])('Continue with %s', (_, state, expected) => {
    expect(photoSteps(state)).toMatchObject(expected)
  })

  it.each<[string, PhotoState, number]>([
    ['the free reads', stateOf([null]), 2],
    ['the free reads, with a page that was read', stateOf([TUNES, null]), 2],
    ['the free reads, all taken', stateOf([null, null, null, null]), 0],
    ['one import', stateOf([null, null], { allowance: PREMIUM }), 18],
    ['the month', stateOf([null], { allowance: { ...PREMIUM, photo_pages_this_month: 95 } }), 4],
    ['one import, with no known allowance', stateOf([null], { allowance: null }), 19],
  ])('leaves room for more pages by the limit of %s', (_, state, room) => {
    expect(photoSteps(state).room).toBe(room)
  })

  it.each<[PhotoState['block'], boolean]>([
    [null, true],
    ['day', true],
    ['unavailable', true],
    ['free', false],
    ['month', false],
  ])('a page can be read again with the limit %s: %s', (block, canRetry) => {
    expect(photoSteps(stateOf([DAY_LIMIT], { block })).canRetry).toBe(canRetry)
  })

  it('returns to a review only while no page gave tunes since', () => {
    const reviewedPages = new Set([0])
    const canReturn = (...results: AIReadResult[]) =>
      photoSteps(stateOf(results, { reviewedPages })).canReturnToReview
    expect(canReturn(TUNES, NO_TUNES)).toBe(true)
    expect(canReturn(TUNES, TUNES)).toBe(false)
    expect(photoSteps(stateOf([TUNES])).canReturnToReview).toBe(false)
  })

  it('removes only a page whose read is not spent', () => {
    const state = stateOf([TUNES, NO_TUNES, FAILED, DAY_LIMIT, null, null], {
      underWay: new Set([4]),
    })
    const { canRemove } = photoSteps(state)
    expect(state.pages.map(canRemove)).toEqual([false, false, true, true, false, true])
  })
})
