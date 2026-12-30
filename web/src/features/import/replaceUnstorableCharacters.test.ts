import { expect, test } from 'vitest'
import { replaceUnstorableCharacters } from './replaceUnstorableCharacters'

test.each([
  ['a null character', 'Lost\0Girl', 'Lost\ufffdGirl'],
  ['the first half of an emoji', 'Lost \ud83dGirl', 'Lost \ufffdGirl'],
  ['the second half of an emoji', 'Lost \ude00Girl', 'Lost \ufffdGirl'],
  ['the halves of an emoji in the wrong order', '\ude00\ud83d', '\ufffd\ufffd'],
  ['no whole emoji', 'Lost Girl \ud83d\ude00', 'Lost Girl \ud83d\ude00'],
])('replaces %s', (_, text, stored) => {
  expect(replaceUnstorableCharacters(text)).toBe(stored)
})
