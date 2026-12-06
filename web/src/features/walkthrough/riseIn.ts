import type { MotionProps } from 'motion/react'
import { WALKTHROUGH_MOTION } from '../../theme/motion'

/**
 * Motion props that lift a piece in on mount, at `order` in its group's stagger, for the
 * walkthrough's screens that rise in one piece after another. Under reduced motion the piece
 * shows in place.
 */
export function riseIn(
  order: number,
  reduceMotion: boolean,
): Pick<MotionProps, 'initial' | 'animate' | 'transition'> {
  return {
    initial: reduceMotion ? false : { opacity: 0, y: WALKTHROUGH_MOTION.rise },
    animate: { opacity: 1, y: 0 },
    transition: {
      duration: WALKTHROUGH_MOTION.arrival,
      ease: WALKTHROUGH_MOTION.arrivalEase,
      delay: order * WALKTHROUGH_MOTION.stagger,
    },
  }
}
