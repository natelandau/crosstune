import { expect, it } from 'vitest'
import { PITCH_BADGE } from './playerToolCopy'

it.each([
  { case: 'whole semitones with no decimal', cents: 200, badge: '+2' },
  { case: 'whole semitones down', cents: -1200, badge: '−12' },
  { case: 'a part semitone with one decimal', cents: 230, badge: '+2.3' },
  { case: 'a decimal of zero off a whole semitone', cents: 201, badge: '+2.0' },
  { case: 'a half up, from whole cents', cents: 205, badge: '+2.1' },
  { case: 'a negative half as its positive one', cents: -205, badge: '−2.1' },
  { case: 'the smallest shift up as more than zero', cents: 1, badge: '+0.1' },
  { case: 'the smallest shift down as more than zero', cents: -1, badge: '−0.1' },
])('shows $case', ({ cents, badge }) => {
  expect(PITCH_BADGE(cents)).toBe(badge)
})
