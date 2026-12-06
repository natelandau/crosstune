import { WALKTHROUGH_STEP_TIMES_MS } from '../../theme/motion'

/** One player on the sample recording: the name its chip shows and the initials in its disc. */
export interface SamplePlayer {
  name: string
  initials: string
}

const [RECORD_START_MS = 0, RECORD_STOP_MS = 0] = WALKTHROUGH_STEP_TIMES_MS.recording

/** The recording the walkthrough makes: where and when, who played, and its levels. */
export const NEW_SAMPLE_RECORDING = {
  title: 'Recording 1',
  place: 'Floyd, Virginia',
  time: 'Today · 8:14 PM',
  players: [
    { name: 'Ruth', initials: 'RM' },
    { name: 'Sam', initials: 'SB' },
  ] satisfies SamplePlayer[],
  /** How long the recorder runs, from the timeline's start of recording to its stop, in ms. */
  lengthMs: RECORD_STOP_MS - RECORD_START_MS,
  /** The input levels the live waveform draws in turn, repeated, and the saved row draws once. */
  levels: [
    0.08, 0.14, 0.22, 0.18, 0.3, 0.26, 0.12, 0.2, 0.34, 0.28, 0.16, 0.24, 0.3, 0.2, 0.1, 0.18, 0.26,
    0.32, 0.22, 0.14, 0.28, 0.34, 0.24, 0.18, 0.3, 0.22, 0.12, 0.26, 0.32, 0.2, 0.16, 0.28, 0.22,
    0.3, 0.18, 0.12, 0.24, 0.2, 0.14, 0.1,
  ],
} as const

/**
 * The levels the live waveform has drawn `elapsedMs` into recording, oldest first: one per
 * `intervalMs`, the recording's length at most.
 */
export function liveLevels(elapsedMs: number, intervalMs: number): number[] {
  const { levels, lengthMs } = NEW_SAMPLE_RECORDING
  const count = Math.floor(Math.min(Math.max(elapsedMs, 0), lengthMs) / intervalMs)
  return Array.from({ length: count }, (_, index) => levels[index % levels.length] ?? 0)
}

/** The recording drawing's phases: the recorder ready, then recording, then the saved recording. */
export type RecordingPhase = 'ready' | 'recording' | 'saved'

/** Where the recording drawing stands after `stepsPassed` steps: its phase, and whether its tune is linked. */
interface RecordingProgress {
  phase: RecordingPhase
  isTuneLinked: boolean
}

/** Step 1 starts recording, step 2 saves it, and step 3 links its tune. */
export function recordingProgress(stepsPassed: number): RecordingProgress {
  return {
    phase: stepsPassed <= 0 ? 'ready' : stepsPassed === 1 ? 'recording' : 'saved',
    isTuneLinked: stepsPassed >= 3,
  }
}
