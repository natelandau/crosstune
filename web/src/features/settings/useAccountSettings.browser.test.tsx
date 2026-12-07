import { renderHook } from '@testing-library/react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { dataProviders, testSession } from '../../test/providers'
import { SIGNED_IN_OFFLINE } from './settingsCopy'
import { useAccountSettings } from './useAccountSettings'

const clerk = vi.hoisted(() => ({
  signOut: vi.fn(async () => {}),
  user: null as {
    fullName?: string | null
    primaryEmailAddress?: { emailAddress: string }
  } | null,
}))

vi.mock('@clerk/react', () => ({
  useAuth: () => ({ signOut: clerk.signOut }),
  useUser: () => ({ user: clerk.user }),
}))

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
  clerk.signOut.mockClear()
  clerk.user = {
    fullName: 'Nate Landau',
    primaryEmailAddress: { emailAddress: 'nate@example.com' },
  }
})

describe('useAccountSettings', () => {
  it('names the signed-in account', () => {
    const { result } = renderHook(() => useAccountSettings(), { wrapper: dataProviders({ db }) })
    expect(result.current.identity).toEqual({ name: 'Nate Landau', email: 'nate@example.com' })
    expect(result.current.label).toBe('nate@example.com')
  })

  it('has no identity in an offline session', () => {
    clerk.user = null
    const { result } = renderHook(() => useAccountSettings(), {
      wrapper: dataProviders({ db, session: { ...testSession, offline: true } }),
    })
    expect(result.current.identity).toBeNull()
    expect(result.current.offline).toBe(true)
    expect(result.current.label).toBe(SIGNED_IN_OFFLINE)
  })
})
