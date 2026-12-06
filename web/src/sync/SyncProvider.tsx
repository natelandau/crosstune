import {
  createContext,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useSyncExternalStore,
  type ReactNode,
} from 'react'
import { useAnalytics } from '../usage/AnalyticsProvider'
import { reportDeviceStorage } from '../usage/deviceStorage'
import { createApiClient } from '../api/client'
import { useAuthSession } from '../auth/AuthContext'
import { API_ORIGIN } from '../config'
import { useDb } from '../db/DbProvider'
import { APP_VERSION } from '../version'
import { createSyncEngine } from './engine'
import { startLeaveGuard } from './leaveGuard'
import { startSyncTriggers } from './triggers'
import type { SyncEngine, SyncStatus, TransferStatus } from './types'

// Exported so tests can inject a fake engine without going through SyncProvider.
// eslint-disable-next-line react-refresh/only-export-components
export const SyncContext = createContext<SyncEngine | null>(null)

export function SyncProvider({
  children,
  onAccountCreated,
  onFirstResponse,
}: {
  children: ReactNode
  /** Called when the API says a request created the account. Keep it stable: a new one rebuilds the engine. */
  onAccountCreated?: () => void
  /** Called once, when the API first answers with a status below 400. Keep it stable, as above. */
  onFirstResponse?: () => void
}) {
  const db = useDb()
  const { getToken, offline, userId } = useAuthSession()
  const analytics = useAnalytics()
  const engine = useMemo(
    () =>
      createSyncEngine({
        db,
        api: createApiClient({
          baseUrl: API_ORIGIN,
          getToken,
          userId,
          clientVersion: APP_VERSION,
          onAccountCreated: () => {
            analytics.whenIdentified(userId, () => analytics.send('account_created', {}))
            onAccountCreated?.()
          },
          onFirstResponse,
        }),
        analytics,
      }),
    [db, getToken, analytics, userId, onAccountCreated, onFirstResponse],
  )
  useEffect(() => {
    engine.resume()
    const stopTriggers = startSyncTriggers(engine, db)
    const stopLeaveGuard = startLeaveGuard(db)
    return () => {
      stopTriggers()
      stopLeaveGuard()
      engine.stop()
    }
  }, [engine, db])
  const reportedStorage = useRef(false)
  useEffect(() => {
    if (reportedStorage.current) return
    reportedStorage.current = true
    reportDeviceStorage(db, analytics).catch((error: unknown) => {
      console.warn('analytics: storage check failed', error)
    })
  }, [db, analytics])
  // A session admitted without Clerk has no token, so every run until Clerk loads fails as
  // offline and the engine sits in its backoff, which can hold the first real sync for a minute.
  const wasOffline = useRef(offline)
  useEffect(() => {
    if (wasOffline.current && !offline) void engine.sync()
    wasOffline.current = offline
  }, [engine, offline])
  return <SyncContext.Provider value={engine}>{children}</SyncContext.Provider>
}

// This file pairs a provider component with its hooks, the point of a context module.
// eslint-disable-next-line react-refresh/only-export-components
export function useSyncEngine(): SyncEngine {
  const engine = useContext(SyncContext)
  if (!engine) throw new Error('useSyncEngine must be used inside SyncProvider')
  return engine
}

function subscribeOnline(callback: () => void) {
  window.addEventListener('online', callback)
  window.addEventListener('offline', callback)
  return () => {
    window.removeEventListener('online', callback)
    window.removeEventListener('offline', callback)
  }
}

/** Browser connectivity (`navigator.onLine`), kept live. */
// eslint-disable-next-line react-refresh/only-export-components
export function useOnline(): boolean {
  return useSyncExternalStore(subscribeOnline, () => navigator.onLine)
}

/** The push and pull of rows. Reads 'offline' whenever the browser is. */
// eslint-disable-next-line react-refresh/only-export-components
export function useSyncStatus(): SyncStatus {
  const engine = useSyncEngine()
  const status = useSyncExternalStore(engine.subscribe, engine.status)
  return useOnline() ? status : 'offline'
}

/**
 * Recording and scan file uploads and downloads, which run apart from row sync. Reads
 * 'offline' whenever the browser is.
 */
// eslint-disable-next-line react-refresh/only-export-components
export function useTransferStatus(): TransferStatus {
  const engine = useSyncEngine()
  const status = useSyncExternalStore(engine.subscribeTransfer, engine.transferStatus)
  return useOnline() ? status : 'offline'
}

/** When the engine last finished a sync, or null if none has finished since the page loaded. */
// eslint-disable-next-line react-refresh/only-export-components
export function useLastSyncedAt(): string | null {
  const engine = useSyncEngine()
  return useSyncExternalStore(engine.subscribe, engine.lastSyncedAt)
}
