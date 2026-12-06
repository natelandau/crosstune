import {
  motion,
  useAnimationFrame,
  useMotionValue,
  useReducedMotionConfig,
  useTransform,
  type MotionValue,
} from 'motion/react'
import { useMemo, useRef } from 'react'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'
import { useElementSize } from '../../../ui/useElementSize'
import { LOOP_NAME_TAB } from '../../practice/loopNameTab'
import { playheadShare, type PracticePlayhead } from '../practicePlayhead'
import type { ShareSpan } from '../shareSpan'
import { SAMPLE_PRACTICE } from '../samplePractice'
import { spreadBars } from './spreadBars'

const WAVEFORM = { height: 76, maxBarWidth: 4, gap: 2 }

const percent = (share: number) => `${share * 100}%`

/** The waveform's bars in the current color: every bar, or with `within`, only the bars inside it. */
function Bars({ width, within = null }: { width: number; within?: ShareSpan | null }) {
  const { height, maxBarWidth, gap } = WAVEFORM
  const { barWidth, bars } = useMemo(
    () => spreadBars({ levels: SAMPLE_PRACTICE.levels, width, height, maxBarWidth, gap, within }),
    [width, height, maxBarWidth, gap, within],
  )
  return (
    <svg width={width} height={height} className="absolute inset-0">
      {bars.map((bar, index) => (
        <rect
          key={index}
          x={bar.x}
          y={bar.y}
          width={barWidth}
          height={bar.height}
          rx={barWidth / 2}
        />
      ))}
    </svg>
  )
}

/** Keep `share` at `playhead`'s place, read from `clock` (ms) on each frame while it shows. */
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
 * The playhead line, at `playhead`'s place read from `clock` (ms) while `isPlaying`, and held
 * where it last stood otherwise. Frames are read only while it plays.
 */
function PlayheadLine({
  playhead,
  isPlaying,
  clock,
}: {
  playhead: PracticePlayhead
  isPlaying: boolean
  clock: () => number
}) {
  const share = useMotionValue(playheadShare(playhead, clock()))
  const left = useTransform(share, percent)
  return (
    <>
      {isPlaying && <FollowPlayhead share={share} playhead={playhead} clock={clock} />}
      <motion.div
        className="bg-playhead absolute -inset-y-2 w-0.5 -translate-x-1/2"
        style={{ left }}
      />
    </>
  )
}

/**
 * The practice player's waveform with its playhead, which moves while `isPlaying`. Once
 * `isLooping`, a bracket named for the loop grows over its stretch, the bars inside turn the
 * loop's color, and the playhead repeats there. The loop takes the colors the practice screen
 * draws a loop in.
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
  const ref = useRef<HTMLDivElement>(null)
  const { width } = useElementSize(ref)
  const span = SAMPLE_PRACTICE.repeatedSpan
  const { arrival, arrivalEase, stateChange, loopBracketStartScale } = WALKTHROUGH_MOTION
  const entrance = reduceMotion ? { duration: 0 } : { duration: arrival, ease: arrivalEase }
  const shown = isLooping ? 1 : 0
  return (
    // Room above for the bracket, which reaches past the bars.
    <div className="loop-color w-full pt-1.5" data-color={SAMPLE_PRACTICE.repeatedLoopColor}>
      <div ref={ref} className="relative h-[76px] w-full">
        <div className="fill-text-tertiary">
          <Bars width={width} />
        </div>
        <motion.div
          className="fill-(--loop)"
          initial={false}
          animate={{ opacity: shown }}
          transition={reduceMotion ? { duration: 0 } : stateChange}
        >
          <Bars width={width} within={span} />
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
        <PlayheadLine playhead={playhead} isPlaying={isPlaying} clock={clock} />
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
