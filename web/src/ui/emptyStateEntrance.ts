import type { MotionProps } from 'motion/react'
import { WALKTHROUGH_MOTION } from '../theme/motion'

/** Every kind of list an empty screen's placeholder rows can be shaped like. */
export const PLACEHOLDER_KINDS = ['tune', 'list', 'recording'] as const
export type PlaceholderKind = (typeof PLACEHOLDER_KINDS)[number]

/** How many placeholder rows an empty state draws, so the parts under them take their turn after. */
export const PLACEHOLDER_ROW_COUNT = 3

const HIDDEN = { opacity: 0, y: WALKTHROUGH_MOTION.rise }
const SHOWN = { opacity: 1, y: 0 }

/**
 * Motion props for one part of an empty state's entrance: it rises into place at `order` in the
 * stagger once the screen has `settled`, and fades as the caller's `AnimatePresence` removes it,
 * sinking too when `sinksOnExit`. Under reduced motion the part shows in place.
 */
export function emptyStatePartMotion({
  order,
  settled,
  reduceMotion,
  sinksOnExit = false,
}: {
  order: number
  settled: boolean
  reduceMotion: boolean
  sinksOnExit?: boolean
}): Pick<MotionProps, 'initial' | 'animate' | 'exit' | 'transition'> {
  return {
    initial: reduceMotion ? false : HIDDEN,
    animate: settled || reduceMotion ? SHOWN : HIDDEN,
    exit: {
      opacity: 0,
      y: sinksOnExit ? WALKTHROUGH_MOTION.rise : 0,
      transition: {
        duration: WALKTHROUGH_MOTION.departure,
        ease: WALKTHROUGH_MOTION.departureEase,
      },
    },
    transition: {
      duration: WALKTHROUGH_MOTION.arrival,
      ease: WALKTHROUGH_MOTION.arrivalEase,
      delay: order * WALKTHROUGH_MOTION.stagger,
    },
  }
}
