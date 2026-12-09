import { PITCH_LABEL } from '../../../ui/player/playerToolCopy'
import { Minus, Plus } from 'lucide-react'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'
import { SAMPLE_PRACTICE } from '../samplePractice'
import { semitonesRaised } from '../walkthroughCopy'
import { RollingText } from './RollingText'
import { SampleControlTitle } from './SampleControlTitle'
import { CONTROL_PANEL } from './tuneCardLayout'

/** One of the drawn stepper's minus and plus discs. */
function StepDisc({ icon: Icon }: { icon: typeof Minus }) {
  return (
    <span className="bg-surface text-primary grid size-[30px] place-items-center rounded-full">
      <Icon className="size-3.5" strokeWidth={2.5} aria-hidden />
    </span>
  )
}

/** The practice player's pitch: a drawn stepper's minus and plus around the semitones. */
export function SamplePitchControl({ semitones }: { semitones: number }) {
  return (
    <div className={CONTROL_PANEL}>
      <SampleControlTitle title={PITCH_LABEL}>
        <span className="flex items-center gap-2.5">
          <StepDisc icon={Minus} />
          {/* The widest value holds the readout's width, so the plus stays put as it changes. */}
          <span className="t-secondary text-primary t-num inline-grid justify-items-center font-normal">
            <span className="invisible [grid-area:1/1]" aria-hidden>
              {semitonesRaised(SAMPLE_PRACTICE.raisedSemitones)}
            </span>
            <RollingText
              testId="walkthrough-pitch-readout"
              text={semitonesRaised(semitones)}
              value={semitones}
              transition={WALKTHROUGH_MOTION.stateChange}
              className="[grid-area:1/1]"
            />
          </span>
          <StepDisc icon={Plus} />
        </span>
      </SampleControlTitle>
    </div>
  )
}
