import { expect, it } from 'vitest'
import { emulateReducedMotion } from '../test/reducedMotion'
import { renderWithProviders } from '../test/render'
import { DownloadingGlyph, NowPlayingGlyph } from './rowGlyphs'

it('pulses the now-playing glyph', async () => {
  const screen = renderWithProviders(<NowPlayingGlyph />)
  const icon = () => screen.container.querySelector('[data-playing-glyph] svg')!
  await expect.poll(() => getComputedStyle(icon()).animationName).not.toBe('none')
})

it('does not animate the now-playing glyph under reduced motion', async () => {
  await emulateReducedMotion()
  const screen = renderWithProviders(<NowPlayingGlyph />)
  const icon = screen.container.querySelector('[data-playing-glyph] svg')!
  await expect.poll(() => getComputedStyle(icon).animationName).toBe('none')
})

it('spins the downloading arc, and hides it under reduced motion', async () => {
  const screen = renderWithProviders(<DownloadingGlyph />)
  const arc = () => screen.container.querySelector('[data-downloading-arc]')!
  await expect.poll(() => getComputedStyle(arc()).animationName).not.toBe('none')
  screen.unmount()
  await emulateReducedMotion()
  const reduced = renderWithProviders(<DownloadingGlyph />)
  const still = reduced.container.querySelector('[data-downloading-arc]')!
  await expect.poll(() => getComputedStyle(still).display).toBe('none')
})
