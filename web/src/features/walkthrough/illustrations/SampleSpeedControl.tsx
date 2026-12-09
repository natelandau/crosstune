import { SPEED_BADGE, SPEED_LABEL } from '../../../ui/player/playerToolCopy'
import { motion, useReducedMotionConfig } from 'motion/react'
import { RECORDING_RANGES } from '../../../api/vocabulary'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'
import { RollingText } from './RollingText'
import { SampleControlTitle } from './SampleControlTitle'
import { CONTROL_PANEL } from './tuneCardLayout'

/** The practice player's speed: its readout over a drawn slider whose thumb slides to the speed. */
export function SampleSpeedControl({ percent }: { percent: number }) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const { min, max } = RECORDING_RANGES.speed_percent
  const share = `${((percent - min) / (max - min)) * 100}%`
  const change = reduceMotion
    ? { duration: 0 }
    : { duration: WALKTHROUGH_MOTION.arrival, ease: WALKTHROUGH_MOTION.arrivalEase }
  return (
    <div className={`${CONTROL_PANEL} flex flex-col gap-1.5`}>
      <SampleControlTitle title={SPEED_LABEL}>
        <RollingText
          testId="walkthrough-speed-readout"
          text={SPEED_BADGE(percent)}
          value={percent}
          transition={change}
          className="t-num text-primary"
        />
      </SampleControlTitle>
      <div className="relative h-5">
        <div className="absolute inset-x-0 top-1/2 h-1 -translate-y-1/2 rounded-(--radius-capsule) bg-(--border-strong)" />
        {/* The thumb's travel: the track less one thumb, so the thumb stays on the track at both ends. */}
        <div className="absolute inset-y-0 right-5 left-0">
          {/* Content-box padding adds half a thumb, so the fill reaches the thumb's center. */}
          <motion.div
            className="absolute top-1/2 left-0 box-content h-1 -translate-y-1/2 rounded-(--radius-capsule) bg-(--accent-track) pr-2.5"
            initial={false}
            animate={{ width: share }}
            transition={change}
          />
          <motion.div
            className="bg-surface-raised absolute top-0 size-5 rounded-(--radius-capsule) shadow-(--shadow-control)"
            initial={false}
            animate={{ left: share }}
            transition={change}
          />
        </div>
      </div>
    </div>
  )
}
