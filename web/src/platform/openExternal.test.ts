import { describe, expect, it, vi } from 'vitest'
import { isWebUrl, openExternal } from './openExternal'

describe('openExternal', () => {
  it('opens the page in a new tab that cannot reach back into this one', () => {
    const open = vi.spyOn(window, 'open').mockReturnValue(null)

    openExternal('https://example.com/tune')

    expect(open).toHaveBeenCalledWith('https://example.com/tune', '_blank', 'noopener,noreferrer')
  })
})

describe('isWebUrl', () => {
  it('takes only an http or https page', () => {
    expect(isWebUrl('https://www.slippery-hill.com/content/x')).toBe(true)
    expect(isWebUrl('http://example.com')).toBe(true)
    expect(isWebUrl('javascript:alert(1)')).toBe(false)
    expect(isWebUrl('file:///etc/passwd')).toBe(false)
    expect(isWebUrl('data:text/html,hi')).toBe(false)
    expect(isWebUrl('not a url')).toBe(false)
    expect(isWebUrl('')).toBe(false)
  })
})
