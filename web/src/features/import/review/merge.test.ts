import { expect, it } from 'vitest'
import { foundTune } from '../foundTune'
import { hasBothLinks } from './merge'

const FIRST = 'https://www.youtube.com/watch?v=abcdefghijk'
const FIRST_SHORT = 'https://youtu.be/abcdefghijk'
const SECOND = 'https://www.youtube.com/watch?v=lmnopqrstuv'

const withLinks = (...urls: string[]) =>
  foundTune('Sally Ann', { links: urls.map((url) => ({ url, title: null })) })

it.each([
  { name: 'one different link each', earlier: [FIRST], later: [SECOND], both: true },
  { name: 'the same recording', earlier: [FIRST], later: [FIRST_SHORT], both: false },
  { name: 'two links in one row', earlier: [FIRST, SECOND], later: [], both: false },
  { name: 'three links', earlier: [FIRST, SECOND], later: ['https://a.test/x'], both: false },
])('a merged tune has both links only when each row gave one: $name', (c) => {
  expect(hasBothLinks(withLinks(...c.earlier), withLinks(...c.later))).toBe(c.both)
})
