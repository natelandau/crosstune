import { describe, expect, it } from 'vitest'

import { isNewClerkAccount } from './newAccount'

const now = Date.parse('2026-12-05T12:00:00Z')
const minutesAgo = (minutes: number) => new Date(now - minutes * 60_000)

describe('isNewClerkAccount', () => {
  it.each([
    ['no creation date', null, false],
    ['created now', minutesAgo(0), true],
    ['9 minutes ago', minutesAgo(9), true],
    ['exactly 10 minutes ago', minutesAgo(10), true],
    ['11 minutes ago', minutesAgo(11), false],
    ['1 minute in the future', minutesAgo(-1), true],
    ['exactly 10 minutes in the future', minutesAgo(-10), true],
    ['11 minutes in the future', minutesAgo(-11), false],
  ])('%s', (_name, createdAt, expected) => {
    expect(isNewClerkAccount(createdAt, now)).toBe(expected)
  })
})
