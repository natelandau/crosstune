import { expect, it } from 'vitest'
import { emulateReducedMotion } from '../test/reducedMotion'
import { renderWithProviders } from '../test/render'
import { DownloadingGlyph, NowPlayingGlyph } from './rowGlyphs'

it('does not animate the now-playing glyph under reduced motion', async () => {
  await emulateReducedMotion()
  const screen = renderWithProviders(<NowPlayingGlyph />)
  const glyph = screen.container.querySelector('[data-playing-glyph]')!
  await expect.poll(() => glyph.isConnected).toBe(true)
  expect(glyph.getAnimations({ subtree: true })).toEqual([])
})

it('hides the downloading arc under reduced motion', async () => {
  await emulateReducedMotion()
  const reduced = renderWithProviders(<DownloadingGlyph />)
  const still = reduced.container.querySelector('[data-downloading-arc]')!
  await expect.poll(() => getComputedStyle(still).display).toBe('none')
})
