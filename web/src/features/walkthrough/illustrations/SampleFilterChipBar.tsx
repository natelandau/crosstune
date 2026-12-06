import { motion, useReducedMotionConfig } from 'motion/react'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'
import { CAPSULE_RADIUS_PX } from '../../../theme/shape'
import { CapsuleLabel } from '../../../ui/Capsule'
import { useEntered } from '../pageArrival'
import { chipIsOn, chipLabel, FILTER_CHIPS, type FilterStep } from '../sample'

// Fades the cut edge, so a chip past it reads as more of the bar, not a clipped label. A mask
// reads only alpha; the role stands in for opaque.
const END_FADE = 'linear-gradient(to right, var(--page-background) calc(100% - 1rem), transparent)'

/**
 * The filter chips over the sample list, on one line, settling in one after another once the
 * page arrives. A chip that turns on changes its fill and grows to its filter's label. A window
 * too narrow for the last chip cuts it at the end edge rather than widening the page.
 */
export function SampleFilterChipBar({ filter }: { filter: FilterStep }) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const entered = useEntered()
  const { stateChange } = WALKTHROUGH_MOTION
  return (
    <div
      className="flex shrink-0 gap-2 overflow-hidden"
      style={{ maskImage: END_FADE, WebkitMaskImage: END_FADE }}
    >
      {FILTER_CHIPS.map((chip, index) => (
        <motion.span
          key={chip.label}
          // Rises in from above once its page arrives.
          initial={entered ? false : { opacity: 0, y: -WALKTHROUGH_MOTION.rise }}
          animate={entered ? { opacity: 1, y: 0 } : { opacity: 0, y: -WALKTHROUGH_MOTION.rise }}
          transition={{
            duration: WALKTHROUGH_MOTION.arrival,
            ease: WALKTHROUGH_MOTION.arrivalEase,
            delay: index * WALKTHROUGH_MOTION.stagger,
          }}
          className="shrink-0"
        >
          <CapsuleLabel
            as={motion.span}
            layout
            transition={{ layout: stateChange }}
            set={chipIsOn(chip, filter)}
            className="whitespace-nowrap transition-colors"
            style={{
              transitionDuration: `${reduceMotion ? 0 : stateChange.visualDuration}s`,
              // The capsule's radius in style, where Motion keeps it round while the width scales.
              borderRadius: CAPSULE_RADIUS_PX,
            }}
          >
            {/* Takes the chip's layout, so the label keeps its shape while the chip's width changes. */}
            <motion.span layout="position" transition={{ layout: stateChange }}>
              {chipLabel(chip, filter)}
            </motion.span>
          </CapsuleLabel>
        </motion.span>
      ))}
    </div>
  )
}
