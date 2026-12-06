import { motion, useReducedMotionConfig } from 'motion/react'
import { useState } from 'react'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'

const DOT_DIAMETER = 58
const STOP_SIZE = 28
const STOP_RADIUS = 6

/**
 * The drawn record button: a red dot in a ring. Once `isStarted`, the button presses itself in,
 * then springs back as its dot becomes a rounded stop square. A recorder put back at rest shows
 * its dot again.
 */
export function SampleRecordButton({ isStarted }: { isStarted: boolean }) {
  const reduceMotion = useReducedMotionConfig() ?? false
  // A button drawn already started has no press to play.
  const [pressEnded, setPressEnded] = useState(isStarted)
  const [wasStarted, setWasStarted] = useState(isStarted)
  if (isStarted !== wasStarted) {
    setWasStarted(isStarted)
    setPressEnded(false)
  }
  const isPressed = isStarted && !pressEnded && !reduceMotion
  const showsStop = isStarted && (pressEnded || reduceMotion)
  const { press, spring, stateChange } = WALKTHROUGH_MOTION
  const dot = showsStop ? STOP_SIZE : DOT_DIAMETER
  return (
    <motion.div
      data-testid="walkthrough-record-button"
      data-state={showsStop ? 'stop' : 'ready'}
      className="bg-page grid size-20 place-items-center rounded-full border-4 border-(--border-strong)"
      initial={false}
      animate={{ scale: isPressed ? WALKTHROUGH_MOTION.pressScale : 1 }}
      transition={isPressed ? press : spring}
      onAnimationComplete={() => {
        if (isPressed) setPressEnded(true)
      }}
    >
      <motion.div
        className="bg-record"
        initial={false}
        animate={{ width: dot, height: dot, borderRadius: showsStop ? STOP_RADIUS : dot / 2 }}
        transition={reduceMotion ? { duration: 0 } : showsStop ? spring : stateChange}
      />
    </motion.div>
  )
}
