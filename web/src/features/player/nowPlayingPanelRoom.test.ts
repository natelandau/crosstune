import { expect, it } from 'vitest'
import { dockBarFitsListToggles, nowPlayingPanelMinWidth } from './nowPlayingPanelRoom'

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

it("a link's dock bar keeps Shuffle and Repeat in less width than a recording's", () => {
  const room = { rootFontSize: 16, density: 'pointer' } as const
  const fitsAt = (hasScrubber: boolean) =>
    [...Array(1000).keys()].find((barWidth) =>
      dockBarFitsListToggles({ ...room, barWidth, hasScrubber }),
    )
  expect(fitsAt(false)).toBeLessThan(fitsAt(true)!)
})
