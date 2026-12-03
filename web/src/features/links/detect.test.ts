import { describe, expect, it } from 'vitest'
import { youtubeId } from './detect'

// Detection itself is checked against fixtures/link-detection in detect.shared.test.ts.
describe('youtubeId', () => {
  it('extracts a playable youtube id only for youtube links', () => {
    expect(youtubeId({ provider: 'youtube', provider_ref: 'dQw4w9WgXcQ' })).toBe('dQw4w9WgXcQ')
    expect(youtubeId({ provider: 'spotify', provider_ref: 'track:x' })).toBeNull()
  })
})
