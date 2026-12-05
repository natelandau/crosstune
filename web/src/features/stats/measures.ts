import { GraduationCap, Mic, Music, Play, type LucideIcon } from 'lucide-react'
import type { StatsColor } from '../../theme/tokens'
import type { Measure, MeasureValues, PreviousValues } from './types'

/** Each data color as a CSS value, so a mark follows the appearance. */
export const STATS_COLOR_VALUES: Record<StatsColor, string> = {
  tunes_added: 'var(--stats-tunes-added)',
  tunes_learned: 'var(--stats-tunes-learned)',
  recordings: 'var(--stats-recordings)',
  time_playing: 'var(--stats-time-playing)',
  people: 'var(--stats-people)',
  places: 'var(--stats-places)',
}

/** Each data color's tint, for the fill under a glyph or a label drawn in that color. */
export const STATS_TINT_VALUES: Record<StatsColor, string> = {
  tunes_added: 'var(--stats-tunes-added-tint)',
  tunes_learned: 'var(--stats-tunes-learned-tint)',
  recordings: 'var(--stats-recordings-tint)',
  time_playing: 'var(--stats-time-playing-tint)',
  people: 'var(--stats-people-tint)',
  places: 'var(--stats-places-tint)',
}

/** Each data color's tint under a highlight card. */
export const STATS_CARD_TINT_VALUES: Record<StatsColor, string> = {
  tunes_added: 'var(--stats-tunes-added-card-tint)',
  tunes_learned: 'var(--stats-tunes-learned-card-tint)',
  recordings: 'var(--stats-recordings-card-tint)',
  time_playing: 'var(--stats-time-playing-card-tint)',
  people: 'var(--stats-people-card-tint)',
  places: 'var(--stats-places-card-tint)',
}

/** The icon each measure carries into its tile, its chip, and the Over time card. */
export const MEASURE_ICONS: Record<Measure, LucideIcon> = {
  tunes_added: Music,
  tunes_learned: GraduationCap,
  recordings: Mic,
  time_playing: Play,
}

/** The measures in the order of the tiles and chips. */
export const MEASURES: readonly Measure[] = [
  'tunes_added',
  'tunes_learned',
  'recordings',
  'time_playing',
]

/** The measures a musician sees: Tunes learned only for one who uses learning. */
export function shownMeasures(usesLearning: boolean): Measure[] {
  return MEASURES.filter((measure) => usesLearning || measure !== 'tunes_learned')
}

/** A measure's total, or null for time playing in a period before tracking started. */
export function measureTotal(
  values: MeasureValues | PreviousValues,
  measure: Measure,
): number | null {
  return measure === 'time_playing' ? values.time_playing_ms : values[measure]
}
