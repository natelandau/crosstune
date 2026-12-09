import { useMemo } from 'react'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'
import { Waveform } from '../../../ui/player/Waveform'
import { liveLevels } from '../sampleRecording'

/**
 * The drawn recorder's live waveform, drawn as the recorder's own bars: one new level per
 * interval of `elapsedMs` enters at the right edge and scrolls left.
 */
export function SampleLiveWaveform({ elapsedMs }: { elapsedMs: number }) {
  const levels = useMemo(
    () => liveLevels(elapsedMs, WALKTHROUGH_MOTION.liveLevelIntervalMs),
    [elapsedMs],
  )
  return <Waveform size="live" levels={levels} heightClass="h-20" />
}
