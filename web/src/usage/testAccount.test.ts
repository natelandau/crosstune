import { describe, expect, it } from 'vitest'
import { isTestAccountEmail } from './testAccount'

describe('isTestAccountEmail', () => {
  it.each([
    ['a+clerk_test@crosstune.app', true],
    ['review+clerk_test@example.com', true],
    ['A+CLERK_TEST@Example.com', true],
    ['a@crosstune.app', false],
    ['clerk_test@crosstune.app', false],
    ['qa+clerk_test1@crosstune.app', true],
    ['a+clerk_test.b@crosstune.app', true],
    ['a@b+clerk_test', false],
    ['', false],
  ])('%s is a test account: %s', (email, expected) => {
    expect(isTestAccountEmail(email)).toBe(expected)
  })
})
