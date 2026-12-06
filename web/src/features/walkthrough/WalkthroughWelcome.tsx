import { motion, useReducedMotionConfig } from 'motion/react'
import { Mark } from '../../ui/Mark'
import { riseIn } from './riseIn'
import { WELCOME_HEADLINE } from './walkthroughCopy'

/**
 * The screen before the walkthrough's first page: the mark over the welcome headline, centered,
 * rising in one after the other. It has no controls. Under reduced motion both show in place.
 */
export function WalkthroughWelcome() {
  const reduceMotion = useReducedMotionConfig() ?? false
  return (
    <div className="flex h-full flex-col items-center justify-center gap-6 px-6 text-center">
      <motion.div {...riseIn(0, reduceMotion)}>
        <Mark className="h-18" />
      </motion.div>
      <motion.h1 className="t-screen-title" {...riseIn(1, reduceMotion)}>
        {WELCOME_HEADLINE}
      </motion.h1>
    </div>
  )
}
