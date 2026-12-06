import type { EventName, SentEvent, TipName } from '../../usage/events'

/** When a tip may show and when its lesson is learned, read from the events the app sends. */
export interface TipRule {
  /** Whether this event is the action that makes the tip worth showing. */
  unlocksOn: (...event: SentEvent) => boolean
  /** Whether this event shows the person already does what the tip teaches, ending it for good. */
  endsOn: (...event: SentEvent) => boolean
  /** The tip waits for no event: its screen alone decides when it is worth showing. */
  unlockedFromStart?: true
}

const never = () => false
const isEvent =
  (target: EventName) =>
  (...[name]: SentEvent) =>
    name === target

/**
 * Every tip's rule. No action site knows about tips: an event the app already sends unlocks the
 * tip that explains what comes next, and doing what a tip teaches ends it.
 */
export const TIP_RULES: Record<TipName, TipRule> = {
  tune_actions: {
    unlocksOn: (name, props) =>
      name === 'tune_created' || (name === 'import_completed' && props.count_bucket !== '0'),
    endsOn: isEvent('tune_archived'),
  },
  list_order: {
    unlocksOn: (name, props) =>
      name === 'tunes_added_to_list' || (name === 'list_created' && props.count_bucket !== '0'),
    endsOn: isEvent('list_reordered'),
  },
  link_options: {
    unlocksOn: never,
    endsOn: isEvent('link_removed'),
    unlockedFromStart: true,
  },
  // The web sends no event as playback starts, so the loop controls' screen shows this tip only
  // while a recording plays.
  loops: {
    unlocksOn: never,
    endsOn: isEvent('loop_set'),
    unlockedFromStart: true,
  },
  archived_tunes: {
    unlocksOn: (name, props) =>
      name === 'tune_archived' ||
      (name === 'bulk_edit_applied' && props.action === 'archive' && props.archived === true),
    endsOn: (name, props) => name === 'catalog_filtered' && props.filter === 'archived',
  },
}

// Kept here, beside the rules, so the end-to-end suite can mark every tip done without loading
// the app's analytics modules.
export const TIP_KEY_PREFIX = 'crosstune.tips.'

/** The storage key of the tip record of `userId`. */
export const tipStorageKey = (userId: string) => `${TIP_KEY_PREFIX}${userId}`
