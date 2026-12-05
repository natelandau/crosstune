import type { Level } from '../types'

/** The heatmap ramp's fill for each step; an empty cell has none. */
export const HEAT_FILLS: Record<Level, string> = {
  0: '',
  1: 'bg-(--heatmap-1)',
  2: 'bg-(--heatmap-2)',
  3: 'bg-(--heatmap-3)',
  4: 'bg-(--heatmap-4)',
}
