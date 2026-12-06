import { describe, expect, it, vi } from 'vitest'

import {
  clearWalkthroughPending,
  isWalkthroughPending,
  markWalkthroughPending,
  subscribeWalkthroughPending,
} from './pendingWalkthrough'

describe('pending walkthrough', () => {
  it('tracks each user separately and tells subscribers', () => {
    const listener = vi.fn()
    const unsubscribe = subscribeWalkthroughPending(listener)
    try {
      markWalkthroughPending('u1')
      expect(isWalkthroughPending('u1')).toBe(true)
      expect(isWalkthroughPending('u2')).toBe(false)
      expect(listener).toHaveBeenCalledTimes(1)

      clearWalkthroughPending('u1')
      expect(isWalkthroughPending('u1')).toBe(false)
      expect(listener).toHaveBeenCalledTimes(2)

      unsubscribe()
      markWalkthroughPending('u1')
      expect(listener).toHaveBeenCalledTimes(2)
    } finally {
      unsubscribe()
      clearWalkthroughPending('u1')
    }
  })

  it('warns without the user ID and does not throw when storage fails', () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    const setItem = vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
      throw new DOMException('full', 'QuotaExceededError')
    })
    try {
      expect(() => markWalkthroughPending('u3')).not.toThrow()
      expect(warn.mock.calls[0]?.[0]).toContain('crosstune.walkthroughPending.<user>')
    } finally {
      setItem.mockRestore()
      warn.mockRestore()
    }
  })
})
