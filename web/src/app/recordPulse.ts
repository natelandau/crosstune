import { useEffect, useRef, useSyncExternalStore } from 'react'
import { useAuthSession } from '../auth/AuthContext'
import { createStoredFlag } from '../platform/storage'
import { FIRST_RUN_MOTION } from '../theme/motion'
import { useSettledAfterWalkthrough } from '../ui/firstRunSignal'

/** Whether this browser has pulsed the record control for a user. */
const pulseShown = createStoredFlag('crosstune.recordPulseShown.')

/** How long one request lasts: the ring's pulses, after which a remounted control stays still. */
const PULSE_MS = FIRST_RUN_MOTION.recordPulseRepeats * FIRST_RUN_MOTION.ringPulse * 1000

let requested = false
let expiry: ReturnType<typeof setTimeout> | undefined
const listeners = new Set<() => void>()

function setRequested(next: boolean) {
  clearTimeout(expiry)
  expiry = next ? setTimeout(() => setRequested(false), PULSE_MS) : undefined
  if (requested === next) return
  requested = next
  for (const listener of listeners) listener()
}

function subscribe(listener: () => void): () => void {
  listeners.add(listener)
  return () => {
    listeners.delete(listener)
  }
}

/** Read whether a screen asks the record control to pulse, for the control to draw its ring. */
export function useRecordPulseRequested(): boolean {
  return useSyncExternalStore(subscribe, () => requested)
}

/**
 * Pulse the record control the first time this browser shows the user an empty screen that
 * invites a recording, once the empty state's entrance starts. The pulse ends when it has played,
 * when the screen stops being empty, or when the screen unmounts.
 */
export function useRecordPulseOnFirstVisit(empty: boolean): void {
  const { userId } = useAuthSession()
  const settled = useSettledAfterWalkthrough()
  const claimedRef = useRef(false)

  // Ends the pulse in the effect body rather than its cleanup, since StrictMode's extra cleanup
  // would end a pulse that a ref keeps from starting again.
  useEffect(() => {
    if (!empty) {
      if (claimedRef.current) setRequested(false)
      return
    }
    if (claimedRef.current || !settled || pulseShown.isSet(userId)) return
    // A pulse storage cannot record would play again on every visit, so it never plays.
    if (!pulseShown.set(userId)) return
    claimedRef.current = true
    setRequested(true)
  }, [empty, settled, userId])

  useEffect(
    () => () => {
      if (claimedRef.current) setRequested(false)
    },
    [],
  )
}
