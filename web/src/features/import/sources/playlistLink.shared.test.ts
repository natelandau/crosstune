import { expect, test } from 'vitest'
import cases from '../../../../../fixtures/import/playlist-links.json'
import { playlistServiceOf } from './playlistLink'

// The Swift client reads the same file, so both clients open the same playlist links.
test.each(cases)('$name', ({ input, expected }) => {
  expect(playlistServiceOf(input)).toBe(expected?.provider ?? null)
})
