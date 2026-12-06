import { motion } from 'motion/react'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'
import { useEntered } from '../pageArrival'
import { SAMPLE_TUNES } from '../sample'
import { SampleTuneList } from './SampleTuneList'
import { SampleTuneRow } from './SampleTuneRow'

/**
 * The opening page's drawing: the sample tune list filling in row by row once the page arrives.
 * The list carries on to the filters page as it is.
 */
export function OpeningIllustration() {
  const entered = useEntered()
  const above = { opacity: 0, y: -WALKTHROUGH_MOTION.rise }
  return (
    <div className="flex h-full flex-col">
      <SampleTuneList>
        {SAMPLE_TUNES.map((tune, index) => (
          <motion.div
            key={tune.name}
            // Each row settles down into its place from just above it once the page arrives.
            initial={entered ? false : above}
            animate={entered ? { opacity: 1, y: 0 } : above}
            transition={{
              duration: WALKTHROUGH_MOTION.arrival,
              ease: WALKTHROUGH_MOTION.arrivalEase,
              delay: index * WALKTHROUGH_MOTION.stagger,
            }}
          >
            <SampleTuneRow tune={tune} />
          </motion.div>
        ))}
      </SampleTuneList>
    </div>
  )
}
