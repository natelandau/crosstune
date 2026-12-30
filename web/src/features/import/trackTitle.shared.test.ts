import { describe, expect, test } from 'vitest'
import cases from '../../../../fixtures/import/track-titles.json'
import { cleanTrackTitle } from './trackTitle'

describe('cleanTrackTitle', () => {
  // The Swift client reads the same file, so both clients clean every track title the same way.
  test.each(cases)('$name', (c) => {
    expect(cleanTrackTitle(c.input)).toBe(c.title)
  })

  // Ignoring case in Unicode would make this long s equal an ASCII one.
  test('a letter outside ASCII never spells a note', () => {
    expect(cleanTrackTitle('Lost Girl (Rema\u017fter)')).toBe('Lost Girl (Rema\u017fter)')
  })
})
