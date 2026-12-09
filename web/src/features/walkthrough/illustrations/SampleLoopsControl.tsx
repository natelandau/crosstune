import { LOOPS_LABEL } from '../../../ui/player/playerToolCopy'
import { useReducedMotionConfig } from 'motion/react'
import { useRef } from 'react'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'
import { CapsuleLabel } from '../../../ui/Capsule'
import { loopChipLabel, SAMPLE_PRACTICE } from '../samplePractice'
import { LOOP_ON } from '../walkthroughCopy'
import { SampleControlTitle } from './SampleControlTitle'
import { useFitsInRow } from './useFitsInRow'
import { CONTROL_PANEL } from './tuneCardLayout'

/** The space between loop chips, in a row or stacked. */
const CHIP_GAP_PX = 8

/**
 * The practice player's loops: whether a loop repeats, over a chip for each loop. The
 * repeated loop's chip fills once `isLooping`.
 */
export function SampleLoopsControl({ isLooping }: { isLooping: boolean }) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const chipsRef = useRef<HTMLDivElement>(null)
  // Side by side while both fit, stacked when they would not.
  const chipsFit = useFitsInRow(chipsRef, CHIP_GAP_PX)
  const colorChange = {
    transitionDuration: `${reduceMotion ? 0 : WALKTHROUGH_MOTION.stateChange.visualDuration}s`,
  }
  return (
    <div className={`${CONTROL_PANEL} flex flex-col gap-2`}>
      <SampleControlTitle title={LOOPS_LABEL}>
        <span
          className={`transition-colors ${isLooping ? 'text-accent' : 'text-tertiary'}`}
          style={colorChange}
        >
          {LOOP_ON}
        </span>
      </SampleControlTitle>
      <div ref={chipsRef} className={`flex gap-2 ${chipsFit ? '' : 'flex-col items-start'}`}>
        {SAMPLE_PRACTICE.loops.map((loop) => (
          <CapsuleLabel
            key={loop.name}
            set={isLooping && loop === SAMPLE_PRACTICE.repeatedLoop}
            className="t-num shrink-0 whitespace-nowrap transition-colors"
            style={colorChange}
          >
            {loopChipLabel(loop)}
          </CapsuleLabel>
        ))}
      </div>
    </div>
  )
}
