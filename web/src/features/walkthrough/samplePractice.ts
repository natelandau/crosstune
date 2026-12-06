import { pickColor, type PlacedLoop } from '../../domain/loopModel'
import { formatDuration } from '../../text/format'
import { SAMPLE_RECORDING } from './sample'
import { NEW_SAMPLE_RECORDING } from './sampleRecording'

/** A loop on the practice page's recording: its name and the stretch it repeats. */
interface SampleLoop {
  name: string
  startMs: number
  endMs: number
}

const LOOPS: readonly SampleLoop[] = [
  { name: 'A part', startMs: 4000, endMs: 30_000 },
  { name: 'B part', startMs: 58_000, endMs: 91_000 },
]
const REPEATED_LOOP_INDEX = 1
const REPEATED_LOOP = LOOPS[REPEATED_LOOP_INDEX]!

/** The repeated loop's color slot: the one the app gives it, made after the loop before it. */
function repeatedLoopColor(): number {
  const placed: PlacedLoop[] = []
  for (const loop of LOOPS.slice(0, REPEATED_LOOP_INDEX + 1)) {
    const span = { startMs: loop.startMs, endMs: loop.endMs }
    placed.push({ ...span, id: loop.name, color: pickColor(span, placed) })
  }
  return placed.at(-1)!.color
}

const LENGTH_MS = SAMPLE_RECORDING.ms

/**
 * The recording the practice page plays: the musician's recording of the followed tune, its
 * loops, and the settings the page changes.
 */
export const SAMPLE_PRACTICE = {
  title: NEW_SAMPLE_RECORDING.title,
  lengthMs: LENGTH_MS,
  loops: LOOPS,
  /** The loop the page turns on. */
  repeatedLoop: REPEATED_LOOP,
  repeatedLoopColor: repeatedLoopColor(),
  /** Where the repeated loop sits, as shares of the recording's length from 0 to 1. */
  repeatedSpan: { start: REPEATED_LOOP.startMs / LENGTH_MS, end: REPEATED_LOOP.endMs / LENGTH_MS },
  slowedSpeedPercent: 75,
  raisedSemitones: 2,
  /** The waveform's bars, left to right, as shares of its height. */
  levels: [
    0.19, 0.36, 0.62, 0.48, 0.83, 0.69, 0.31, 0.55, 1.0, 0.76, 0.4, 0.67, 0.86, 0.52, 0.26, 0.48,
    0.74, 0.95, 0.6, 0.36, 0.79, 1.0, 0.67, 0.48, 0.86, 0.6, 0.31, 0.71, 0.93, 0.55, 0.4, 0.79, 0.6,
    0.86, 0.48, 0.31, 0.67, 0.55, 0.36, 0.26, 0.57, 0.43, 0.24, 0.14, 0.33, 0.48, 0.29, 0.17,
  ],
} as const

/** A loop's chip: its name and where it starts, as `B part · 0:58`. */
export function loopChipLabel(loop: SampleLoop): string {
  return [loop.name, formatDuration(loop.startMs)].join(' · ')
}

/** Where the practice drawing stands after `stepsPassed` steps: controls risen, speed, pitch, and the loop. */
export interface PracticeProgress {
  controlsShown: number
  speedPercent: number
  semitones: number
  isLooping: boolean
}

/**
 * Steps 1 to 3 raise the speed, pitch, and loops controls; step 4 slows the speed, step 5
 * raises the pitch, and step 6 turns the loop on.
 */
export function practiceProgress(stepsPassed: number): PracticeProgress {
  return {
    controlsShown: Math.min(Math.max(stepsPassed, 0), 3),
    speedPercent: stepsPassed >= 4 ? SAMPLE_PRACTICE.slowedSpeedPercent : 100,
    semitones: stepsPassed >= 5 ? SAMPLE_PRACTICE.raisedSemitones : 0,
    isLooping: stepsPassed >= 6,
  }
}

/** The recording's length at `speedPercent`, as the player shows it: slower plays longer. */
export function practiceLengthText(speedPercent: number): string {
  return formatDuration(Math.trunc((SAMPLE_PRACTICE.lengthMs * 100) / speedPercent))
}
