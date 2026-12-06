import { motion, useReducedMotionConfig } from 'motion/react'
import type { ReactNode } from 'react'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'

/**
 * Hold a piece `distance` px below its place, faded out, until `isShown`, then lift it in with
 * the shared entrance at `order` in its group's stagger. Pieces that a timeline already spaces apart take
 * order 0. Under reduced motion the piece only fades, in place and with no delay.
 */
export function SampleRise({
  order = 0,
  distance = WALKTHROUGH_MOTION.rise,
  isShown,
  className,
  children,
}: {
  order?: number
  distance?: number
  isShown: boolean
  className?: string
  children: ReactNode
}) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const { arrival, arrivalEase, stagger, reducedFade, fadeEase } = WALKTHROUGH_MOTION
  return (
    <motion.div
      className={className}
      initial={false}
      animate={{ opacity: isShown ? 1 : 0, y: isShown || reduceMotion ? 0 : distance }}
      transition={
        reduceMotion
          ? { duration: reducedFade, ease: fadeEase }
          : { duration: arrival, ease: arrivalEase, delay: order * stagger }
      }
    >
      {children}
    </motion.div>
  )
}
