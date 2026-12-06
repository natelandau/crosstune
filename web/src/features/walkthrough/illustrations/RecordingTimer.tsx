import { motion, useReducedMotionConfig } from 'motion/react'
import { formatDuration } from '../../../text/format'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'
import { RollingText } from './RollingText'

const { stateChange, digitChange, ringPulse, fadeEase, recordPulseFade } = WALKTHROUGH_MOTION

/** The recording dot, which fades in while recording and pulses until it stops. */
function RecordingDot({ isRecording }: { isRecording: boolean }) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const pulses = isRecording && !reduceMotion
  return (
    <motion.span
      className="grid size-2"
      initial={false}
      animate={{ opacity: isRecording ? 1 : 0 }}
      transition={reduceMotion ? { duration: 0 } : stateChange}
    >
      <motion.span
        className="bg-record rounded-full"
        initial={false}
        animate={{ opacity: pulses ? [1, 1 - recordPulseFade, 1] : 1 }}
        transition={
          pulses ? { duration: ringPulse, ease: fadeEase, repeat: Infinity } : { duration: 0 }
        }
      />
    </motion.span>
  )
}

/**
 * The recorder's running time, `m:ss` of `elapsedMs`. A digit that changes rolls up: the new one
 * rises in from below as the old one leaves above.
 */
export function RecordingTimer({
  elapsedMs,
  isRecording,
}: {
  elapsedMs: number
  isRecording: boolean
}) {
  return (
    <div className="flex items-center gap-2">
      <RecordingDot isRecording={isRecording} />
      <RollingText
        text={formatDuration(elapsedMs)}
        transition={digitChange}
        className="t-screen-title text-primary t-num font-semibold"
      />
    </div>
  )
}
