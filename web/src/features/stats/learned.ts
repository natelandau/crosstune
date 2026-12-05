import { compareText } from '../../text/spelling'
import { localDate } from './calendar'
import type { StatsInput, StatsStatusChange } from './types'

/**
 * The local date each live user-tune was learned, by user-tune ID: its `learned_on` when the
 * musician set one, whatever its status is today, else its first change into known from
 * another status. A change with no `from_status` stamps a tune's status when it was created,
 * so a tune created as known, as from an imported catalog, is never learned.
 */
export function learnedDates(input: StatsInput): Map<string, string> {
  const live = input.user_tunes.filter((userTune) => !userTune.deleted_at)
  const firstKnown = new Map<string, StatsStatusChange>()
  for (const change of input.status_changes) {
    if (change.to_status !== 'known' || !change.from_status || !change.user_tune_id) continue
    const held = firstKnown.get(change.user_tune_id)
    const isEarlier =
      !held ||
      (Date.parse(change.changed_at) - Date.parse(held.changed_at) ||
        compareText(change.id, held.id)) < 0
    if (isEarlier) firstKnown.set(change.user_tune_id, change)
  }
  const dates = new Map<string, string>()
  for (const userTune of live) {
    const change = firstKnown.get(userTune.id)
    if (userTune.learned_on) dates.set(userTune.id, userTune.learned_on)
    else if (change) dates.set(userTune.id, localDate(change.changed_at, input.time_zone))
  }
  return dates
}

/**
 * Whether the musician tracks learning: a live tune has a learned date. Without it the page
 * leaves out every Tunes learned figure.
 */
export function usesLearning(input: StatsInput): boolean {
  return learnedDates(input).size > 0
}
