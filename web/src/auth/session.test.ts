import { afterEach, describe, expect, it } from 'vitest'
import {
  accountDeletedHere,
  clearAccountDeletedHere,
  forgetUser,
  markAccountDeletedHere,
  rememberedUser,
  rememberUser,
} from './session'

describe('session', () => {
  afterEach(() => {
    forgetUser()
    clearAccountDeletedHere()
  })

  it('remembers and forgets the last signed-in user', () => {
    rememberUser('user_1')
    expect(rememberedUser()).toBe('user_1')
    forgetUser()
    expect(rememberedUser()).toBeNull()
  })

  it('remembers the account found deleted in this browser session until cleared', () => {
    expect(accountDeletedHere()).toBeNull()
    markAccountDeletedHere('user_1')
    // Reading twice must not consume it, so a StrictMode double render still sees it.
    expect(accountDeletedHere()).toBe('user_1')
    expect(accountDeletedHere()).toBe('user_1')
    // A new browser session must not show titles or Export, so the mark never reaches localStorage.
    expect(Object.values(sessionStorage)).toContain('user_1')
    expect(Object.values(localStorage)).not.toContain('user_1')
    clearAccountDeletedHere()
    expect(accountDeletedHere()).toBeNull()
  })
})
