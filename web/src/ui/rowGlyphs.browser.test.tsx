import { expect, it } from 'vitest'
import { emulateReducedMotion } from '../test/reducedMotion'
import { renderWithProviders } from '../test/render'
import { DownloadingGlyph, NowPlayingGlyph } from './rowGlyphs'

it('does not animate the now-playing glyph under reduced motion', async () => {
  await emulateReducedMotion()
  const screen = renderWithProviders(<NowPlayingGlyph />)
  const icon = screen.container.querySelector('[data-playing-glyph] svg')!
  await expect.poll(() => getComputedStyle(icon).animationName).toBe('none')
})

it('hides the downloading arc under reduced motion', async () => {
  await emulateReducedMotion()
  const reduced = renderWithProviders(<DownloadingGlyph />)
  const still = reduced.container.querySelector('[data-downloading-arc]')!
  await expect.poll(() => getComputedStyle(still).display).toBe('none')
})
