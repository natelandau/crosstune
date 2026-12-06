import type { ShareSpan } from '../shareSpan'

/** One drawn bar: its left edge, top, and height. Every bar of a spread shares one width. */
interface SpreadBar {
  x: number
  y: number
  height: number
}

/**
 * Spread one bar per level evenly across `width`, each centered on its slot, for a drawn
 * waveform that fits its levels to its width rather than scrolling them. A bar is at most
 * `maxBarWidth` wide, narrower when the slots leave less than `gap` between bars, and never
 * shorter than it is wide nor taller than `height`. With `within`, only the bars whose centers
 * fall inside it, as shares of the width.
 */
export function spreadBars({
  levels,
  width,
  height,
  maxBarWidth,
  gap = 0,
  gain = 1,
  within = null,
}: {
  levels: readonly number[]
  width: number
  height: number
  maxBarWidth: number
  gap?: number
  gain?: number
  within?: ShareSpan | null
}): { barWidth: number; bars: SpreadBar[] } {
  const pitch = width / levels.length
  const barWidth = Math.max(1, Math.min(maxBarWidth, pitch - gap))
  const bars: SpreadBar[] = []
  // Not yet measured: no room for a bar, and no width to take shares of.
  if (width <= 0) return { barWidth, bars }
  levels.forEach((level, index) => {
    const center = (index + 0.5) * pitch
    const share = center / width
    if (within && (share < within.start || share > within.end)) return
    const bar = Math.min(height, Math.max(barWidth, level * height * gain))
    bars.push({ x: center - barWidth / 2, y: (height - bar) / 2, height: bar })
  })
  return { barWidth, bars }
}
