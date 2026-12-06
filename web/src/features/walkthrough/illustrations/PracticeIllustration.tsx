import { useReducedMotionConfig } from 'motion/react'
import { useState } from 'react'
import { WALKTHROUGH_STEP_TIMES_MS, WALKTHROUGH_MOTION } from '../../../theme/motion'
import { usePageArrived } from '../pageArrival'
import { movePlayhead, stillPlayhead, type PracticePlayhead } from '../practicePlayhead'
import { FEATURED_TUNE } from '../sample'
import {
  practiceLengthText,
  practiceProgress,
  SAMPLE_PRACTICE,
  type PracticeProgress,
} from '../samplePractice'
import { usePageStepsPassed } from '../useStepsPassed'
import { RollingText } from './RollingText'
import { SampleLoopsControl } from './SampleLoopsControl'
import { SamplePitchControl } from './SamplePitchControl'
import { SamplePracticeWaveform } from './SamplePracticeWaveform'
import { SampleRise } from './SampleRise'
import { SampleSpeedControl } from './SampleSpeedControl'
import { SampleTransportDisc } from './SampleTransportDisc'
import { TuneCard } from './TuneCard'
import { CONTROL_PANEL } from './tuneCardLayout'
import { performanceClock } from '../timeline'

/**
 * The drawn playhead, set going once the page arrives and again as the speed or the loop changes.
 * It stands at the start until the page arrives, and under reduced motion stands at the loop's
 * start.
 */
function usePracticePlayhead(progress: PracticeProgress, clock: () => number): PracticePlayhead {
  const reduceMotion = useReducedMotionConfig() ?? false
  const arrived = usePageArrived()
  const [playhead, setPlayhead] = useState(() =>
    stillPlayhead(reduceMotion ? SAMPLE_PRACTICE.repeatedSpan.start : 0),
  )
  const settings = `${arrived} ${progress.speedPercent} ${progress.isLooping}`
  const [lastSettings, setLastSettings] = useState<string | null>(null)
  if (settings !== lastSettings) {
    setLastSettings(settings)
    if (arrived && !reduceMotion) {
      setPlayhead(
        movePlayhead(playhead, {
          nowMs: clock(),
          speedPercent: progress.speedPercent,
          sweepMs: WALKTHROUGH_MOTION.illustrationSweep * 1000,
          loop: progress.isLooping ? SAMPLE_PRACTICE.repeatedSpan : null,
        }),
      )
    }
  }
  return playhead
}

/** The recording's row, playing, over its waveform. */
function Player({ progress, clock }: { progress: PracticeProgress; clock: () => number }) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const arrived = usePageArrived()
  const playhead = usePracticePlayhead(progress, clock)
  return (
    <div className={`${CONTROL_PANEL} flex flex-col gap-3`}>
      <div className="flex items-center gap-2.5">
        <SampleTransportDisc shape="pause" />
        <span className="flex min-w-0 flex-1 flex-col gap-0.5">
          <span className="t-secondary text-primary truncate font-bold">{FEATURED_TUNE.name}</span>
          <span className="t-caption text-secondary truncate">{SAMPLE_PRACTICE.title}</span>
        </span>
        <RollingText
          text={practiceLengthText(progress.speedPercent)}
          transition={WALKTHROUGH_MOTION.stateChange}
          className="t-caption text-secondary t-num"
        />
      </div>
      <SamplePracticeWaveform
        isLooping={progress.isLooping}
        playhead={playhead}
        isPlaying={arrived && !reduceMotion}
        clock={clock}
      />
    </div>
  )
}

/**
 * The practice page's drawing after `stepsPassed` steps of its timeline: a player for the followed tune's
 * recording with its playhead moving, read from `clock` (ms). Its speed, pitch, and loops
 * controls rise in, then the speed slows, the pitch rises, and the B part loop turns on, with
 * the playhead repeating inside it. The card's fill carries in from the recording page.
 */
export function PracticeIllustration({
  stepsPassed,
  clock = performanceClock,
}: {
  stepsPassed: number
  clock?: () => number
}) {
  const progress = practiceProgress(stepsPassed)
  const { controlRise } = WALKTHROUGH_MOTION
  // The timeline spaces the controls apart, so each rises with no stagger of its own.
  const controls = [
    <SampleSpeedControl key="speed" percent={progress.speedPercent} />,
    <SamplePitchControl key="pitch" semitones={progress.semitones} />,
    <SampleLoopsControl key="loops" isLooping={progress.isLooping} />,
  ]
  return (
    <TuneCard>
      <div className="flex flex-col gap-2.5 p-4">
        <Player progress={progress} clock={clock} />
        {controls.map((control, order) => (
          <SampleRise
            key={control.key}
            distance={controlRise}
            isShown={progress.controlsShown > order}
          >
            {control}
          </SampleRise>
        ))}
      </div>
    </TuneCard>
  )
}

/** Draw the practice page, moving through its steps from when the page shows, read from `clock` (ms). */
export function TimedPracticeIllustration({ clock }: { clock: () => number }) {
  return (
    <PracticeIllustration
      stepsPassed={usePageStepsPassed(WALKTHROUGH_STEP_TIMES_MS.practice, clock)}
      clock={clock}
    />
  )
}
