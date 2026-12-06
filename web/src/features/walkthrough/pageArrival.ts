import { useReducedMotionConfig } from 'motion/react'
import { createContext, useContext, useState } from 'react'

/**
 * Whether the walkthrough page around an illustration has finished arriving. Outside a page,
 * such as in a test of one drawing, it counts as arrived.
 */
export const PageArrivedContext = createContext(true)

/** Read whether the page has arrived, so a drawing starts its motion once its page is still. */
export const usePageArrived = (): boolean => useContext(PageArrivedContext)

/**
 * Report whether a drawing's pieces have entered: false until the page first arrives, then true
 * for as long as the drawing shows. True at once under reduced motion, so pieces show in place.
 */
export function useEntered(): boolean {
  const arrived = usePageArrived()
  const reduceMotion = useReducedMotionConfig() ?? false
  const [entered, setEntered] = useState(arrived)
  if (arrived && !entered) setEntered(true)
  return entered || reduceMotion
}
