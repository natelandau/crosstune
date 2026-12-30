import { describe, expect, it, vi } from 'vitest'
import { stampAxes } from '../test/render'
import { emulateReducedMotion } from '../test/reducedMotion'
import { haptic, pop, shake, snapPulse } from './feedback'

function makeElement(): HTMLElement {
  const el = document.createElement('div')
  document.body.append(el)
  return el
}

describe('feedback motion', () => {
  it('skips movement under reduced motion', async () => {
    await emulateReducedMotion()
    const el = makeElement()
    shake(el)
    pop(el)
    snapPulse(el)
    expect(el.getAnimations()).toHaveLength(0)
    el.remove()
  })

  it('vibrates only on touch', () => {
    const vibrate = vi.fn(() => true)
    vi.stubGlobal('navigator', { vibrate })
    try {
      stampAxes({ density: 'touch' })
      haptic()
      expect(vibrate).toHaveBeenCalledTimes(1)
      stampAxes({ density: 'pointer' })
      haptic()
      expect(vibrate).toHaveBeenCalledTimes(1)
    } finally {
      vi.unstubAllGlobals()
    }
  })
})
