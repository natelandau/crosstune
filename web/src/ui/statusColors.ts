import type { TuneStatus } from '../api/vocabulary'

/** Each status's color as a CSS value, for a mark that paints a status through a style. */
export const STATUS_COLORS: Record<TuneStatus, string> = {
  known: 'var(--status-known)',
  learning: 'var(--status-learning)',
  want_to_learn: 'var(--status-unknown)',
}
