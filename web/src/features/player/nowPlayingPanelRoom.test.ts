import { expect, it } from 'vitest'
import { nowPlayingPanelMinWidth } from './nowPlayingPanelRoom'

const REGULAR = { rootFontSize: 16, listColumnWidth: 340, density: 'pointer' } as const

it.each([
  ['a larger text size', { rootFontSize: 17 }],
  ['a wider list column', { listColumnWidth: 480 }],
  ['touch targets', { density: 'touch' }],
] as const)('the Now Playing panel needs a wider window with %s', (_change, change) => {
  expect(nowPlayingPanelMinWidth({ ...REGULAR, ...change })).toBeGreaterThan(
    nowPlayingPanelMinWidth(REGULAR),
  )
})
