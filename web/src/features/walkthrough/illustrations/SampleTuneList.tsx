import { motion } from 'motion/react'
import type { ReactNode } from 'react'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'

/** The list's id across pages, so the opening page's list moves into the filters page's place. */
const LIST_LAYOUT_ID = 'walkthrough-list'

// Fades the last 96px (the iOS value) toward the bottom edge, so a long list reads as
// continuing past the drawing. A mask reads only alpha; the role stands in for opaque.
const BOTTOM_FADE =
  'linear-gradient(to bottom, var(--page-background) calc(100% - 96px), transparent)'

/**
 * The sample rows in a column that fills the illustration from the top, clipped at its bottom
 * edge and fading out toward it. The list carries from one page to the next as one element:
 * its place and its clipped height move together, so the fade moves with the edge.
 */
export function SampleTuneList({ children }: { children: ReactNode }) {
  const move = {
    layout: { duration: WALKTHROUGH_MOTION.arrival, ease: WALKTHROUGH_MOTION.arrivalEase },
  }
  return (
    <motion.div
      layoutId={LIST_LAYOUT_ID}
      transition={move}
      className="min-h-0 flex-1 overflow-hidden"
      style={{ maskImage: BOTTOM_FADE, WebkitMaskImage: BOTTOM_FADE }}
    >
      {/* Takes the list's layout, so its scale never stretches the rows' text. */}
      <motion.div layout="position" transition={move} className="flex flex-col">
        {children}
      </motion.div>
    </motion.div>
  )
}
