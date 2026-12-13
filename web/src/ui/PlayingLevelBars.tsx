import { motion, useReducedMotionConfig } from 'motion/react'
import { DURATION } from '../theme/motion'

/** Each bar's resting height and the heights it moves through, as fractions of the box. */
const BARS = [
  { rest: 0.5, levels: [0.5, 1, 0.35, 0.8, 0.5] },
  { rest: 0.85, levels: [0.85, 0.4, 1, 0.55, 0.85] },
  { rest: 0.65, levels: [0.65, 0.9, 0.45, 1, 0.65] },
]

/**
 * Bars that rise and fall while `moving`, marking the row that is playing. They hold still at
 * rest heights while paused and under reduced motion.
 */
export function PlayingLevelBars({ moving }: { moving: boolean }) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const animated = moving && !reduceMotion
  return (
    <span aria-hidden className="text-accent flex h-4 w-4 items-end justify-between">
      {BARS.map(({ rest, levels }, index) => (
        <motion.span
          key={index}
          className="h-full w-[3px] origin-bottom rounded-full bg-current"
          initial={false}
          animate={{ scaleY: animated ? levels : rest }}
          transition={
            animated
              ? {
                  duration: DURATION.long * levels.length,
                  repeat: Infinity,
                  ease: 'easeInOut',
                  delay: index * DURATION.instant,
                }
              : { duration: 0 }
          }
        />
      ))}
    </span>
  )
}
