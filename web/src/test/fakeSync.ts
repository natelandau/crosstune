import { STUB_USER_NAME } from '../fixture/clerkStub'
import type { AuthSession } from '../auth/AuthContext'
import type { SyncEngine, SyncStatus } from '../sync/types'
import { sessionToken } from './sessionToken'

// Free of Vitest, so a dev-only fixture page can mount the app with the same fakes.

/**
 * A sync engine that answers every call with a quiet default. It counts the runs of `sync`,
 * an override included, and tells `subscribe` listeners when each one ends.
 */
export function fakeEngine(overrides: Partial<SyncEngine> = {}): SyncEngine {
  const { sync: run = async () => {}, ...rest } = overrides
  const listeners = new Set<(status: SyncStatus) => void>()
  let started = 0
  let ended = 0
  const sync = async () => {
    started++
    try {
      await run()
    } finally {
      ended++
      for (const listener of listeners) listener('idle')
    }
  }
  return {
    sync,
    pullLatest: async () => {
      await sync()
      return true
    },
    syncRunsStarted: () => started,
    syncRunsEnded: () => ended,
    status: () => 'idle',
    lastSyncedAt: () => null,
    subscribe: (listener) => {
      listeners.add(listener)
      return () => listeners.delete(listener)
    },
    transfer: async () => {},
    transferStatus: () => 'idle',
    subscribeTransfer: () => () => {},
    resolveLink: async () => null,
    resolveLinks: async () => ({ kind: 'failed' }),
    readTunes: async () => ({ kind: 'failed' }),
    readPlaylist: async () => ({ kind: 'failed' }),
    readAllowance: async () => null,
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
    ...rest,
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

/** A sync run that stays in flight until the test ends it, as a success or a failure. */
export function heldSync() {
  let finish = () => {}
  let fail = (_error: Error) => {}
  const held = {
    calls: 0,
    sync: () =>
      new Promise<void>((resolve, reject) => {
        held.calls++
        finish = resolve
        fail = reject
      }),
    finish: () => finish(),
    fail: (error: Error) => fail(error),
  }
  return held
}
