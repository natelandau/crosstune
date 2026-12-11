import type { Provider } from '../../api/vocabulary'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { serviceOf } from '../../usage/service'
import { useAuthSession } from '../../auth/AuthContext'
import { settingsId, toggleSearchProvider } from '../../commands/settings'
import { useDb } from '../../db/DbProvider'
import { storedSearchProviders } from '../../db/types'
import { useAction } from '../../ui/useAction'
import { useSearchProviders } from './searchProviders'

export interface MusicServicesSetting {
  /** The services a recording search covers; undefined until the settings row has been read. */
  providers: ReadonlySet<Provider> | undefined
  /** Writes one toggle rather than the whole set, so two taps in a row both land. */
  toggle: (provider: Provider, on: boolean) => void
  error: string | null
  clear: () => void
}

/** The streaming services a tune's recording search covers. */
export function useMusicServicesSetting(): MusicServicesSetting {
  const db = useDb()
  const { userId } = useAuthSession()
  const analytics = useAnalytics()
  const providers = useSearchProviders()
  const { clear, error, run } = useAction()
  // Read back from the store so toggles made before an earlier one settled are all in the list.
  const reportProviders = () =>
    db.user_settings.get(settingsId(userId)).then(
      (row) =>
        analytics.send('setting_changed', {
          setting: 'search_providers',
          value: storedSearchProviders(row).map(serviceOf),
        }),
      () => {},
    )
  return {
    providers,
    toggle: (provider, on) =>
      run(() => toggleSearchProvider(db, userId, provider, on).then(reportProviders)),
    error,
    clear,
  }
}
