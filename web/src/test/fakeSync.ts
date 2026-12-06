import { STUB_USER_NAME } from '../fixture/clerkStub'
import type { AuthSession } from '../auth/AuthContext'
import type { SyncEngine } from '../sync/types'
import { sessionToken } from './sessionToken'

// Free of Vitest, so a dev-only fixture page can mount the app with the same fakes.

export function fakeEngine(overrides: Partial<SyncEngine> = {}): SyncEngine {
  return {
    sync: async () => {},
    status: () => 'idle',
    lastSyncedAt: () => null,
    subscribe: () => () => {},
    transfer: async () => {},
    transferStatus: () => 'idle',
    subscribeTransfer: () => () => {},
    resolveLink: async () => null,
    searchRecordings: async () => ({ kind: 'failed' }),
    searchPlaces: async () => ({ kind: 'failed' }),
    reversePlace: async () => ({ kind: 'failed' }),
    mapKitToken: async () => null,
    placeSnapshot: async () => null,
    download: async () => null,
    peaks: async () => null,
    fetchFile: async () => {
      throw new Error('fetchFile is not faked')
    },
    retry: async () => {},
    refreshBilling: async () => {},
    withdraw: async () => 'withdrawn',
    deleteAccount: async () => {},
    onAccountDeleted: () => () => {},
    stop: () => {},
    resume: () => {},
    pullEvents: async () => {},
    ...overrides,
  }
}

/** A signed-in, online session for tests that do not care who is signed in. */
export const testSession: AuthSession = {
  userId: 'user_1',
  getToken: async () => sessionToken('user_1'),
  offline: false,
  name: STUB_USER_NAME,
  createdAt: null,
}
