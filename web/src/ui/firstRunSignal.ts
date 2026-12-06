import { createContext, useContext, useEffect, useState } from 'react'
import { FIRST_RUN_MOTION } from '../theme/motion'

/** What the first-run walkthrough tells the rest of the app. */
export interface FirstRunSignal {
  /** True from the moment the walkthrough is pending until Start, Skip, or Back closes it. */
  walkthroughOpen: boolean
}

export const FirstRunContext = createContext<FirstRunSignal>({ walkthroughOpen: false })

/** Read whether the walkthrough is open, so an animation or tip waits until it closes. */
export function useWalkthroughOpen(): boolean {
  return useContext(FirstRunContext).walkthroughOpen
}

/**
 * Whether the screen has settled: the walkthrough is closed and the screen has rested
 * `FIRST_RUN_MOTION.settleDelayMs` since, so an entrance or tip never plays unseen behind the
 * walkthrough. Stays true for the life of the mount, so what waits on it plays once.
 */
export function useSettledAfterWalkthrough(): boolean {
  const walkthroughOpen = useWalkthroughOpen()
  const [settled, setSettled] = useState(false)
  useEffect(() => {
    if (settled || walkthroughOpen) return
    const timer = setTimeout(() => setSettled(true), FIRST_RUN_MOTION.settleDelayMs)
    return () => clearTimeout(timer)
  }, [settled, walkthroughOpen])
  return settled
}
