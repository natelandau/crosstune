import { AnimatePresence, motion, useReducedMotionConfig } from 'motion/react'
import { useState, type ReactNode } from 'react'
import { FIRST_RUN_MOTION, WALKTHROUGH_MOTION } from '../theme/motion'

const SPREAD = '--attention-ring-spread'

/**
 * Wrap a control to point a new person at it: while `active`, an accent ring spreads from the
 * control's edge and fades, `repeats` times, then rests unseen until `active` turns off and on
 * again. Nothing plays under reduced motion. The ring follows a round or capsule control's shape.
 */
export function AttentionRing({
  active,
  repeats,
  children,
}: {
  active: boolean
  repeats: number
  children: ReactNode
}) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const [finished, setFinished] = useState(false)
  if (!active && finished) setFinished(false)
  const pulsing = active && !finished && !reduceMotion
  return (
    <div className="relative grid">
      {children}
      {/* Its own presence boundary: an ancestor `AnimatePresence initial={false}`, such as the
          phone tab bar's, would otherwise start the ring at its last keyframe, unseen. */}
      <AnimatePresence>
        {pulsing && (
          <motion.span
            aria-hidden
            data-testid="attention-ring"
            className="pointer-events-none absolute inset-0 rounded-(--radius-capsule)"
            style={{ boxShadow: `0 0 0 var(${SPREAD}) var(--accent)` }}
            initial={{ [SPREAD]: '0px', opacity: FIRST_RUN_MOTION.ringStartOpacity }}
            animate={{
              [SPREAD]: ['0px', `${FIRST_RUN_MOTION.ringSpread}px`],
              opacity: [FIRST_RUN_MOTION.ringStartOpacity, 0],
            }}
            transition={{
              duration: FIRST_RUN_MOTION.ringPulse,
              ease: WALKTHROUGH_MOTION.ringPulseEase,
              repeat: repeats - 1,
            }}
            onAnimationComplete={() => setFinished(true)}
          />
        )}
      </AnimatePresence>
    </div>
  )
}
