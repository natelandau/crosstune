import { expect } from 'vitest'
import { page } from 'vitest/browser'

/** The frame that holds a playing link's embed. */
export const embedFrame = () => page.getByCss('iframe')

/** Waits until the embed has loaded to play at once, as after a press on Play. */
export const expectEmbedPlaying = () =>
  expect.element(embedFrame()).toHaveAttribute('src', expect.stringContaining('autoplay=1'))
