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
 * returned report once per save. `notice` is what the save has to say for itself, shown with the
 * report or alone, since a second toast would replace the first. The promise never rejects.
 */
export function useLastPlaceReport(): (
  savedIds: readonly string[],
  notice?: string | null,
) => Promise<void> {
  const db = useDb()
  const analytics = useAnalytics()
  const toast = useToast()
  const premium = usePremiumSheet()
  const limitRef = useLatest(usePlanOrUnknown().recordingLimit)
  // Saving a link twice answers with the recording it already made.
  const reportedId = useRef<string | null>(null)
  return useCallback(
    async (savedIds, notice = null) => {
      const limit = limitRef.current
      const lastPlaced =
        limit === null ? null : (await readPlayingRecordings(db, limit))?.lastPlaceId
      if (
        limit === null ||
        !lastPlaced ||
        !savedIds.includes(lastPlaced) ||
        lastPlaced === reportedId.current
      ) {
        if (notice) toast.show(notice)
        return
      }
      reportedId.current = lastPlaced
      analytics.send('recording_limit_reached', {})
      const message = lastPlaceFilled(limit)
      toast.showWithAction(notice ? `${notice} ${message}` : message, {
        label: BUY_PREMIUM,
        prominent: true,
        onPress: () => premium.open('recordings', 'recording_saved'),
      })
    },
    [db, analytics, toast, premium, limitRef],
  )
}
