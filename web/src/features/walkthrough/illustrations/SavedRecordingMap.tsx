import { motion, useReducedMotionConfig } from 'motion/react'
import { useRef } from 'react'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'
import { useElementSize } from '../../../ui/useElementSize'
import { NEW_SAMPLE_RECORDING } from '../sampleRecording'
import { MapPin, SampleMap } from './SampleMap'
import { mapPinPoint } from './sampleMapGeometry'
import { SampleRise } from './SampleRise'

const PIN = { width: 30, height: 38 }
const RING_SIZE = 24

const {
  arrival,
  arrivalEase,
  stagger,
  reducedFade,
  fadeEase,
  mapSettleScale,
  pinDrop,
  pinDropHeight,
  ringPulse,
  ringPulseEase,
  pulseRepeats,
  ringPulseScale,
  ringRestScale,
  ringRestOpacity,
} = WALKTHROUGH_MOTION

/** The pin drops once the map has begun to settle, and the ring starts pulsing as it settles. */
const PIN_DELAY = stagger * 4
const RING_DELAY = PIN_DELAY * 2

/**
 * The map of where the recording was played. Once `isSaved` it settles from a slight zoom, the
 * pin drops onto the place, a ring pulses under it a few times, and the place's label rises in.
 */
export function SavedRecordingMap({ isSaved }: { isSaved: boolean }) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const ref = useRef<HTMLDivElement>(null)
  const size = useElementSize(ref)
  const point = mapPinPoint(size.width, size.height)
  const settle = { duration: arrival, ease: arrivalEase, delay: stagger }
  return (
    <div
      ref={ref}
      className="relative h-[130px] overflow-hidden rounded-(--radius-walkthrough-panel)"
    >
      <motion.div
        className="absolute inset-0 origin-[50%_55%]"
        initial={false}
        animate={{
          opacity: isSaved ? 1 : 0,
          scale: isSaved || reduceMotion ? 1 : mapSettleScale,
        }}
        transition={settle}
      >
        <SampleMap />
      </motion.div>
      {!reduceMotion && (
        // Fades in small with the map, then spreads and fades `pulseRepeats` times as the pin
        // settles, and rests unseen.
        <motion.div
          className="absolute"
          style={{
            left: point.x - RING_SIZE / 2,
            top: point.y - RING_SIZE / 2,
            width: RING_SIZE,
            height: RING_SIZE,
          }}
          initial={false}
          animate={{ opacity: isSaved ? 1 : 0 }}
          transition={settle}
        >
          <motion.div
            className="bg-tint-strong size-full rounded-full"
            initial={false}
            animate={
              isSaved
                ? { scale: [ringRestScale, ringPulseScale], opacity: [ringRestOpacity, 0] }
                : { scale: ringRestScale, opacity: ringRestOpacity }
            }
            transition={
              isSaved
                ? {
                    duration: ringPulse,
                    ease: ringPulseEase,
                    delay: RING_DELAY,
                    repeat: pulseRepeats - 1,
                  }
                : { duration: 0 }
            }
          />
        </motion.div>
      )}
      <motion.div
        className="absolute"
        style={{ left: point.x - PIN.width / 2, top: point.y - PIN.height, ...PIN }}
        initial={false}
        animate={{
          opacity: isSaved ? 1 : 0,
          y: isSaved || reduceMotion ? 0 : -pinDropHeight,
        }}
        transition={
          reduceMotion
            ? { duration: reducedFade, ease: fadeEase }
            : { ...pinDrop, delay: PIN_DELAY }
        }
      >
        <MapPin className="block h-full w-full" />
      </motion.div>
      <SampleRise order={2} isShown={isSaved} className="absolute bottom-0 left-0 p-2.5">
        <div className="bg-page-translucent flex flex-col rounded-(--radius-walkthrough-map-label) px-2.5 py-1.5">
          <span className="t-secondary text-primary truncate font-semibold">
            {NEW_SAMPLE_RECORDING.place}
          </span>
          <span className="t-caption text-secondary truncate">{NEW_SAMPLE_RECORDING.time}</span>
        </div>
      </SampleRise>
    </div>
  )
}
