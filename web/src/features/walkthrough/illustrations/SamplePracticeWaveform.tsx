import {
  motion,
  useAnimationFrame,
  useMotionValue,
  useReducedMotionConfig,
  type MotionValue,
} from 'motion/react'
import { useMemo } from 'react'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'
import type { Moving } from '../../../ui/moving'
import { Waveform } from '../../../ui/player/Waveform'
import { LOOP_NAME_TAB } from '../../practice/loopNameTab'
import { playheadShare, type PracticePlayhead } from '../practicePlayhead'
import { SAMPLE_PRACTICE } from '../samplePractice'
import { SAMPLE_LOUDEST, samplePeaks } from './samplePeaks'

const HEIGHT_CLASS = 'h-[76px]'

const SAMPLE_PEAKS = samplePeaks(SAMPLE_PRACTICE.levels, SAMPLE_PRACTICE.lengthMs)

const percent = (share: number) => `${share * 100}%`

/**
 * Keep `share` at `playhead`'s place, read from `clock` (ms) on each frame while it shows, so the
 * waveform's playhead follows it while the sample plays and holds where it last stood otherwise.
 */
function FollowPlayhead({
  share,
  playhead,
  clock,
}: {
  share: MotionValue<number>
  playhead: PracticePlayhead
  clock: () => number
}) {
  useAnimationFrame(() => share.set(playheadShare(playhead, clock())))
  return null
}

/**
 * The practice player's waveform with its playhead, which moves while `isPlaying`, the bars it
 * has passed in the played color. Once `isLooping`, a bracket named for the loop grows over its
 * stretch, the bars inside turn the loop's color, and the playhead repeats there. The loop
 * takes the colors the practice screen draws a loop in.
 */
export function SamplePracticeWaveform({
  isLooping,
  playhead,
  isPlaying,
  clock,
}: {
  isLooping: boolean
  playhead: PracticePlayhead
  isPlaying: boolean
  clock: () => number
}) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const share = useMotionValue(playheadShare(playhead, clock()))
  // The bars read the playhead's place as it moves, so the played part follows it.
  const position = useMemo<Moving<number>>(
    () => ({
      get: () => share.get() * SAMPLE_PRACTICE.lengthMs,
      subscribe: (fn) => share.on('change', fn),
    }),
    [share],
  )
  const span = SAMPLE_PRACTICE.repeatedSpan
  const { arrival, arrivalEase, stateChange, loopBracketStartScale } = WALKTHROUGH_MOTION
  const entrance = reduceMotion ? { duration: 0 } : { duration: arrival, ease: arrivalEase }
  const shown = isLooping ? 1 : 0
  return (
    // Room above for the bracket, which reaches past the bars.
    <div className="loop-color w-full pt-1.5" data-color={SAMPLE_PRACTICE.repeatedLoopColor}>
      <div className="relative w-full">
        <Waveform
          size="scrubber"
          peaks={SAMPLE_PEAKS}
          loudest={SAMPLE_LOUDEST}
          lengthMs={SAMPLE_PRACTICE.lengthMs}
          positionMs={position}
          heightClass={HEIGHT_CLASS}
          decorative
        />
        {/* The loop's bars, every one in the loop's color. */}
        <motion.div
          className="absolute inset-0 [--waveform-played:var(--loop)] [--waveform-unplayed:var(--loop)]"
          style={{ clipPath: `inset(0 ${percent(1 - span.end)} 0 ${percent(span.start)})` }}
          initial={false}
          animate={{ opacity: shown }}
          transition={reduceMotion ? { duration: 0 } : stateChange}
        >
          <Waveform
            size="scrubber"
            peaks={SAMPLE_PEAKS}
            loudest={SAMPLE_LOUDEST}
            lengthMs={SAMPLE_PRACTICE.lengthMs}
            positionMs={0}
            heightClass={HEIGHT_CLASS}
            decorative
          />
        </motion.div>
        <motion.div
          data-testid="walkthrough-loop-bracket"
          data-state={isLooping ? 'on' : 'off'}
          className="absolute -inset-y-1.5 rounded-(--radius-inner) border-x-3 border-(--loop) bg-(--loop-tint)"
          style={{ left: percent(span.start), width: percent(span.end - span.start) }}
          initial={false}
          animate={{
            opacity: shown,
            scaleX: isLooping || reduceMotion ? 1 : loopBracketStartScale,
          }}
          transition={entrance}
        />
        {isPlaying && <FollowPlayhead share={share} playhead={playhead} clock={clock} />}
        {/* The name hangs from the top of the loop's stretch, as the practice screen's tab does. */}
        <motion.span
          data-color={SAMPLE_PRACTICE.repeatedLoopColor}
          className={`${LOOP_NAME_TAB} absolute -top-1.5 ml-[3px]`}
          style={{ left: percent(span.start) }}
          initial={false}
          animate={{ opacity: shown }}
          transition={entrance}
        >
          {SAMPLE_PRACTICE.repeatedLoop.name}
        </motion.span>
      </div>
    </div>
  )
}
