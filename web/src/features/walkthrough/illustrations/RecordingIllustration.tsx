import { motion } from 'motion/react'
import { WALKTHROUGH_STEP_TIMES_MS, WALKTHROUGH_MOTION } from '../../../theme/motion'
import { NEW_RECORDING } from '../../capture/recordCopy'
import { NEW_SAMPLE_RECORDING, recordingProgress, type RecordingPhase } from '../sampleRecording'
import { usePageStepsPassed } from '../useStepsPassed'
import { useLiveElapsed } from '../useLiveElapsed'
import { SampleLiveWaveform } from './SampleLiveWaveform'
import { RecordingTimer } from './RecordingTimer'
import { SampleRecordButton } from './SampleRecordButton'
import { SavedRecording } from './SavedRecording'
import { TuneCard } from './TuneCard'
import { performanceClock } from '../timeline'

/**
 * The recorder in `phase`: its title, a live waveform under a running timer drawn from
 * `elapsedMs`, and the record button, which presses itself once recording starts.
 */
function Recorder({ phase, elapsedMs }: { phase: RecordingPhase; elapsedMs: number }) {
  return (
    <div className="grid h-full grid-rows-[1fr_auto_1fr] justify-items-center gap-[18px]">
      <span className="t-secondary text-secondary pt-1.5 font-semibold">{NEW_RECORDING}</span>
      <div className="flex w-full flex-col items-center gap-[18px]">
        <SampleLiveWaveform elapsedMs={elapsedMs} />
        <RecordingTimer
          elapsedMs={Math.min(elapsedMs, NEW_SAMPLE_RECORDING.lengthMs)}
          isRecording={phase === 'recording'}
        />
      </div>
      <SampleRecordButton isStarted={phase !== 'ready'} />
    </div>
  )
}

/**
 * The recording page's drawing after `stepsPassed` steps of its timeline, in two phases. The recorder presses
 * its own record button, draws a live waveform under a running timer read from `clock` (ms), and
 * stops. The saved recording then rises in its place: its row, a map with a pin dropping on
 * where it was played, its players, and the linked tune, which is chosen a moment later. The
 * card's fill carries in from the everything page and on to the practice page.
 */
export function RecordingIllustration({
  stepsPassed,
  clock = performanceClock,
}: {
  stepsPassed: number
  clock?: () => number
}) {
  const { phase, isTuneLinked } = recordingProgress(stepsPassed)
  const isSaved = phase === 'saved'
  const elapsed = useLiveElapsed({
    isRunning: phase === 'recording',
    clock,
    intervalMs: WALKTHROUGH_MOTION.liveLevelIntervalMs,
    limitMs: NEW_SAMPLE_RECORDING.lengthMs,
  })
  return (
    <TuneCard>
      {/* The saved recording sets the card's size, so the recorder and the saved recording share
          one frame and the card never resizes between them. */}
      <div className="relative p-3.5">
        <SavedRecording isSaved={isSaved} isTuneLinked={isTuneLinked} />
        <motion.div
          className="absolute inset-3.5"
          initial={false}
          animate={{ opacity: isSaved ? 0 : 1 }}
          transition={{
            duration: WALKTHROUGH_MOTION.departure,
            ease: WALKTHROUGH_MOTION.departureEase,
          }}
        >
          <Recorder phase={phase} elapsedMs={phase === 'ready' ? 0 : elapsed} />
        </motion.div>
      </div>
    </TuneCard>
  )
}

/** Draw the recording page, moving through its steps from when the page shows, read from `clock` (ms). */
export function TimedRecordingIllustration({ clock }: { clock: () => number }) {
  return (
    <RecordingIllustration
      stepsPassed={usePageStepsPassed(WALKTHROUGH_STEP_TIMES_MS.recording, clock)}
      clock={clock}
    />
  )
}
