import { useCallback } from 'react'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import { useLatest } from '../../ui/useLatest'
import { usePremiumSheet, type PremiumAction } from './PremiumSheetProvider'

/**
 * Gate every way to add a recording. The returned check, called as the musician taps or picks,
 * opens the Plan sheet and answers true when the plan has no room for another recording.
 */
export function useRecordingLimitGate(): (action: PremiumAction) => boolean {
  const roomRef = useLatest(usePlayingRecordings().room)
  const premium = usePremiumSheet()
  return useCallback(
    (action) => {
      if (roomRef.current !== 0) return false
      premium.open('recordings', action)
      return true
    },
    [roomRef, premium],
  )
}
