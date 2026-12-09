import type { Peaks } from '../../../ui/player/peaks'

/** The value a sample level of 1 becomes, which the sample waveforms scale their bars to. */
export const SAMPLE_LOUDEST = 255

/** Sample levels, 0 to 1, as a peaks file's points spread over `lengthMs`, so a shared waveform draws them. */
export function samplePeaks(levels: readonly number[], lengthMs: number): Peaks {
  return {
    pointsPerSecond: (levels.length * 1000) / lengthMs,
    values: Uint8Array.from(levels, (level) => Math.round(level * SAMPLE_LOUDEST)),
  }
}
