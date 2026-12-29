import { registerSW } from 'virtual:pwa-register'
import { createApiClient } from '../api/client'
import { API_ORIGIN } from '../config'
import { APP_VERSION } from '../version'
import { startAnalytics, type AnalyticsClient } from '../usage/client'
import { startErrorReporting } from '../errorReporting'
import { startInstallOffer } from '../platform/installOffer'
import { reloadOnMissingFile } from '../platform/missingFileReload'
import { reloadOnceFree } from '../platform/pageReload'
import { checkKeptAccountsAtLaunch } from '../features/account/keptAccounts'
import { sweepExportStaging } from '../features/settings/export/staging'

/**
 * Starts what runs beside the app for the life of the page: error reporting, analytics, the
 * service worker, the reload for a file a deploy removed, and the install prompt listener. Also frees the files that exports in closed
 * pages staged on disk, and asks whether the accounts whose data this browser kept were deleted.
 * Returns the analytics client for the app to provide.
 */
export function startServices(): AnalyticsClient {
  startErrorReporting()
  const reload = () => location.reload()
  reloadOnMissingFile(window, {
    online: () => navigator.onLine,
    now: Date.now,
    storage: sessionStorage,
    reload,
  })
  // Only a production build sends, even when a development `.env` holds the key.
  const key = import.meta.env.PROD ? import.meta.env.VITE_POSTHOG_KEY : undefined
  // The region call needs no session, so this client never holds a token.
  const api = createApiClient({
    baseUrl: API_ORIGIN,
    getToken: () => Promise.resolve(null),
    userId: null,
    clientVersion: APP_VERSION,
  })
  const analytics = startAnalytics({ key, fetchRegion: () => api.region() })
  registerSW({
    immediate: true,
    // Runs in every open tab, also when another tab's check found the new version.
    onNeedReload: () => reloadOnceFree(reload),
  })
  startInstallOffer()
  void sweepExportStaging()
  void checkKeptAccountsAtLaunch()
  return analytics
}
