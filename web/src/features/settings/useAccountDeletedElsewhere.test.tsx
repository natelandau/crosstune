import { renderHook } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import {
  accountDeletedHere,
  clearAccountDeletedHere,
  clearLocalSignOut,
  locallySignedOutUser,
} from '../../auth/session'
import { openTestDb } from '../../test/db'
import { dataProviders, fakeEngine, testSession } from '../../test/providers'
import { useAccountDeletedElsewhere } from './useAccountDeletedElsewhere'

afterEach(() => {
  clearAccountDeletedHere()
  clearLocalSignOut()
})

describe('useAccountDeletedElsewhere', () => {
  it('signs out and opens the account-deleted screen once the engine hears the account was deleted', async () => {
    let accountDeleted: (() => void) | undefined
    const stop = vi.fn()
    const engine = fakeEngine({
      stop,
      onAccountDeleted: (listener) => {
        accountDeleted = listener
        return () => {
          accountDeleted = undefined
        }
      },
    })
    const signOut = vi.fn(async () => {})
    renderHook(() => useAccountDeletedElsewhere(signOut), {
      wrapper: dataProviders({ db: openTestDb(), engine }),
    })

    await vi.waitFor(() => expect(accountDeleted).toBeDefined())
    accountDeleted!()

    await expect.poll(() => locallySignedOutUser()).toBe(testSession.userId)
    expect(stop).toHaveBeenCalled()
    expect(signOut).toHaveBeenCalled()
    expect(accountDeletedHere()).toBe(testSession.userId)
  })

  it('stops listening once unmounted', async () => {
    let listening = false
    const engine = fakeEngine({
      onAccountDeleted: () => {
        listening = true
        return () => {
          listening = false
        }
      },
    })
    const { unmount } = renderHook(() => useAccountDeletedElsewhere(async () => {}), {
      wrapper: dataProviders({ db: openTestDb(), engine }),
    })
    await vi.waitFor(() => expect(listening).toBe(true))

    unmount()

    expect(listening).toBe(false)
  })
})
