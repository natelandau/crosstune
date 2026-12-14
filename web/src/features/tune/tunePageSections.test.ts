import { expect, it } from 'vitest'
import { tuneRow, userTuneRow } from '../../test/rows'
import type { LocalTune } from '../../db/types'
import { tunePageSections, type TunePageContent } from './tunePageSections'

function content({
  tune = {},
  hasMedia = false,
  scans = 'none',
}: {
  tune?: Partial<LocalTune>
  hasMedia?: boolean
  scans?: 'none' | 'some' | 'reading'
}): TunePageContent {
  return {
    view: {
      tune: tuneRow('t1', 'Cluck Old Hen', tune),
      userTune: userTuneRow('u1', 't1'),
      links: [],
    },
    hasMedia,
    hasScans: scans === 'reading' ? undefined : scans === 'some',
  }
}

it.each([
  [
    'a new tune',
    content({}),
    ['startCard', 'addLyrics', 'addScan', 'notes', 'details', 'lists', 'date'],
  ],
  [
    'a full tune',
    content({
      tune: { lyrics: 'My old hen', composer: 'Kenny Baker' },
      hasMedia: true,
      scans: 'some',
    }),
    ['recordings', 'lyrics', 'scans', 'notes', 'details', 'lists', 'date'],
  ],
  [
    'a tune with lyrics only',
    content({ tune: { lyrics: 'My old hen' } }),
    ['startCard', 'lyrics', 'addScan', 'notes', 'details', 'lists', 'date'],
  ],
  [
    'a tune with scans only',
    content({ scans: 'some' }),
    ['startCard', 'scans', 'addLyrics', 'notes', 'details', 'lists', 'date'],
  ],
  [
    'a tune with recordings or links only',
    content({ hasMedia: true }),
    ['recordings', 'addLyrics', 'addScan', 'notes', 'details', 'lists', 'date'],
  ],
  [
    'a tune whose lyrics are only blank lines',
    content({ tune: { lyrics: '\n  \n' } }),
    ['startCard', 'addLyrics', 'addScan', 'notes', 'details', 'lists', 'date'],
  ],
  [
    'a tune whose scans are still reading',
    content({ scans: 'reading' }),
    ['startCard', 'addLyrics', 'notes', 'details', 'lists', 'date'],
  ],
] as const)('%s shows its parts in page order', (_, input, expected) => {
  expect(tunePageSections(input)).toEqual(expected)
})
