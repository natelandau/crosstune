import { useCallback, useRef } from 'react'
import { readPlayingRecordings } from '../../billing/playingRecordings'
import { usePlanOrUnknown } from '../../billing/usePlan'
import { useDb } from '../../db/DbProvider'
import { useToast } from '../../ui/Toast'
import { useLatest } from '../../ui/useLatest'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { BUY_PREMIUM, lastPlaceFilled } from './planCopy'
import { usePremiumSheet } from './PremiumSheetProvider'

/**
 * Tell the musician when the recordings just saved took the free plan's last place. Call the
 * returned report once per save. The promise never rejects.
 */
export function useLastPlaceReport(): (savedIds: readonly string[]) => Promise<void> {
  const db = useDb()
  const analytics = useAnalytics()
  const toast = useToast()
  const premium = usePremiumSheet()
  const limitRef = useLatest(usePlanOrUnknown().recordingLimit)
  // Saving a link twice answers with the recording it already made.
  const reportedId = useRef<string | null>(null)
  return useCallback(
    async (savedIds) => {
      const limit = limitRef.current
      const lastPlaced =
        limit === null ? null : (await readPlayingRecordings(db, limit))?.lastPlaceId
      if (
        limit === null ||
        !lastPlaced ||
        !savedIds.includes(lastPlaced) ||
        lastPlaced === reportedId.current
      ) {
        return
      }
      reportedId.current = lastPlaced
      analytics.send('recording_limit_reached', {})
      toast.showWithAction(lastPlaceFilled(limit), {
        label: BUY_PREMIUM,
        prominent: true,
        onPress: () => premium.open('recordings', 'view_plan'),
      })
    },
    [db, analytics, toast, premium, limitRef],
  )
}
