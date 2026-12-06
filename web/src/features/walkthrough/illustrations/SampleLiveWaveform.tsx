import { useMemo, useRef } from 'react'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'
import { useElementSize } from '../../../ui/useElementSize'
import { BAR_WIDTH, barCount, createLevels, eachBar, pushLevel } from '../../capture/waveformBars'
import { liveLevels } from '../sampleRecording'

const HEIGHT = 80

/**
 * The drawn recorder's live waveform, drawn as the recorder's own bars: one new level per
 * interval of `elapsedMs` enters at the right edge and scrolls left.
 */
export function SampleLiveWaveform({ elapsedMs }: { elapsedMs: number }) {
  const ref = useRef<HTMLDivElement>(null)
  const { width } = useElementSize(ref)
  const rects = useMemo(() => {
    const bars = createLevels('scrolling')
    const capacity = barCount(width)
    for (const level of liveLevels(elapsedMs, WALKTHROUGH_MOTION.liveLevelIntervalMs)) {
      pushLevel(bars, level, capacity)
    }
    const drawn: { x: number; y: number; height: number }[] = []
    eachBar(bars, width, HEIGHT, (x, y, _width, height) => drawn.push({ x, y, height }))
    return drawn
  }, [elapsedMs, width])
  return (
    <div ref={ref} className="h-20 w-full">
      <svg width={width} height={HEIGHT} className="fill-record block">
        {rects.map(({ x, y, height }) => (
          <rect key={x} x={x} y={y} width={BAR_WIDTH} height={height} rx={BAR_WIDTH / 2} />
        ))}
      </svg>
    </div>
  )
}
