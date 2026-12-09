import { useMemo } from 'react'
import { Waveform, type LevelSource } from '../../ui/player/Waveform'
import { rmsLevel } from '../../ui/player/waveformBars'

const NO_LEVELS: readonly number[] = []

/**
 * A bar waveform drawn from the analyser's time domain, one level per animation frame. It
 * scrolls, or under reduced motion updates fixed bars in place.
 */
export function LiveWaveform({
  analyser,
  paused,
  active,
}: {
  analyser: AnalyserNode | null
  /** Hold the bars still, as during an interruption, without stopping the loop. */
  paused: boolean
  /** Run the animation loop at all; false once there is nothing left to show. */
  active: boolean
}) {
  const source = useMemo<LevelSource | null>(() => {
    if (!analyser || !active) return null
    const data = new Uint8Array(analyser.fftSize)
    return () => {
      analyser.getByteTimeDomainData(data)
      return rmsLevel(data)
    }
  }, [analyser, active])

  return (
    <div className="w-full">
      <Waveform size="live" levels={source ?? NO_LEVELS} held={paused} />
    </div>
  )
}
