import { useIsPresent } from 'motion/react'
import { useLayoutEffect, useRef } from 'react'

/**
 * Keep an element that `AnimatePresence` is taking away focusable until it unmounts, for a
 * surface that hands focus on as it closes, such as an overlay React Aria returns focus from.
 * Motion makes a leaving element inert, which drops the focus inside it to the page as its exit
 * starts, so React Aria finds nothing to return and a screen cannot tell where focus was.
 * @returns The ref for the element `AnimatePresence` animates out: the root of its child.
 */
export function useFocusableWhileExiting<T extends Element>() {
  const ref = useRef<T>(null)
  const isPresent = useIsPresent()
  // Runs in the commit that sets inert, before the browser moves focus out of it.
  useLayoutEffect(() => {
    if (!isPresent) ref.current?.removeAttribute('inert')
  }, [isPresent])
  return ref
}
