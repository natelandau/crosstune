import type { Level } from '../types'

/**
 * A heatmap cell's edge: a ring for the selected cell, a hairline for an empty one so it keeps
 * its slot without reading as a step. The ring is a shadow, so the outline stays free for the
 * focus ring.
 */
export function heatEdge(level: Level, selected: boolean): string {
  if (selected) return 'relative shadow-[0_0_0_2px_var(--text-primary)]'
  return level === 0 ? 'shadow-[inset_0_0_0_1px_var(--border)]' : ''
}

/** The heatmap ramp's fill for each step; an empty cell has none. */
export const HEAT_FILLS: Record<Level, string> = {
  0: '',
  1: 'bg-(--heatmap-1)',
  2: 'bg-(--heatmap-2)',
  3: 'bg-(--heatmap-3)',
  4: 'bg-(--heatmap-4)',
}
