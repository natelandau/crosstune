import { useMemo } from 'react'
import type { PurchasePeriod } from '../../billing/store'
import { useStore } from '../../billing/StoreProvider'
import { holdPageReload } from '../../platform/pageReload'
import { useSyncEngine } from '../../sync/SyncProvider'
import { useToast } from '../../ui/Toast'
import { useFailureReport } from '../../ui/useFailureReport'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import type { PremiumAction } from '../../usage/events'
import { SUBSCRIBE_FAILED_MESSAGE, SUBSCRIBE_FAILED_TITLE, SUBSCRIBED } from './planCopy'

export interface Purchase {
  /**
   * Opens the store's checkout for a period, then brings the new plan to this device. Resolves
   * true as soon as the store says the purchase went through, before the plan is refreshed, and
   * false for a cancel or a failure.
   */
  start(period: PurchasePeriod, action: PremiumAction): Promise<boolean>
}

/** Buys Premium through the web store, saying only whether it finished. */
export function usePurchase(): Purchase {
  const store = useStore()
  const engine = useSyncEngine()
  const toast = useToast()
  const reportFailure = useFailureReport()
  const analytics = useAnalytics()
  return useMemo<Purchase>(
    () => ({
      start(period, action) {
        if (!store) return Promise.resolve(false)
        analytics.send('purchase_started', { period, action })
        return (async () => {
          let outcome
          try {
            outcome = await store.purchase(period)
          } catch (caught) {
            analytics.send('purchase_failed', { period, reason: 'error' })
            void reportFailure({
              alertTitle: SUBSCRIBE_FAILED_TITLE,
              message: SUBSCRIBE_FAILED_MESSAGE,
              cause: caught,
            })
            return false
          }
          if (outcome === 'cancelled') {
            analytics.send('purchase_failed', { period, reason: 'cancelled' })
            return false
          }
          analytics.send('purchase_completed', { period })
          void (async () => {
            // A reload before the plan arrives would offer Premium to a person who just paid.
            const release = holdPageReload()
            try {
              try {
                await engine.refreshBilling()
              } catch (caught) {
                // The store's webhook grants the plan too, and a later sync brings it.
                console.warn('billing: could not refresh after a purchase', caught)
              }
              const synced = engine.sync()
              toast.show(SUBSCRIBED)
              await synced
            } catch (caught) {
              console.warn('billing: could not sync after a purchase', caught)
            } finally {
              release()
            }
          })()
          return true
        })()
      },
    }),
    [store, engine, toast, reportFailure, analytics],
  )
}
