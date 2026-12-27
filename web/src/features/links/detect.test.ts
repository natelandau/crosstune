import { describe, expect, it } from 'vitest'
import { youtubeId } from './detect'
import { normalizeUrl } from './normalizeUrl'

// Detection itself is checked against fixtures/link-detection in detect.shared.test.ts.
describe('youtubeId', () => {
  it('extracts a playable youtube id only for youtube links', () => {
    expect(youtubeId({ provider: 'youtube', provider_ref: 'dQw4w9WgXcQ' })).toBe('dQw4w9WgXcQ')
    expect(youtubeId({ provider: 'spotify', provider_ref: 'track:x' })).toBeNull()
  })
})

// Each expected address is what the API's own cleanup gives for the pasted one.
describe('normalizeUrl', () => {
  it.each([
    ['keeps the first value of a repeated name', '?a=1&b=2&a=3', '?a=1&b=2'],
    ['keeps a name with no value', '?a&b=&&c=1', '?a=&b=&c=1'],
    ['drops only the tracking parameters', '?utm_source=x&si=y&feature=z&sid=1', '?sid=1'],
    ['escapes as a form does', "?q=a b~*'%2B%7e/é", '?q=a+b~%2A%27%2B~%2F%C3%A9'],
    ['drops the fragment and an empty query', '?#part', ''],
    ['keeps a question mark in the query', '??a=1', '?%3Fa=1'],
  ])('%s', (_, pasted, stored) => {
    const page = 'https://example.com/A;b'
    expect(normalizeUrl(`${page}${pasted}`, 'other', null)).toBe(`${page}${stored}`)
  })

  it.each([
    ['HTTP://Example.com:80/a', 'https://Example.com:80/a'],
    ['http://[::1]/a?utm_term=x', 'https://[::1]/a'],
    ['http://[nothing]/a?utm_term=x', 'http://[nothing]/a?utm_term=x'],
    ['http://a\u2100b.com/x', 'http://a\u2100b.com/x'],
  ])('cleans %s only when its host can be read', (pasted, stored) => {
    expect(normalizeUrl(pasted, 'other', null)).toBe(stored)
  })
})
