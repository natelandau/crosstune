import { describe, expect, it } from 'vitest'
import { APP_TIPS, type SentEvent, type TipName } from '../../usage/events'
import { TIP_RULES } from './tips'

const ID = '3f0c1b52-8a7e-4d3a-9c11-2b6f5e0a7d44'

/** One sample of every event a rule reads, and of near misses that must not count. */
const EVENTS = {
  tuneCreated: ['tune_created', { source: 'catalog', fields_set: [], tune_id: ID }],
  importAddedTunes: [
    'import_completed',
    { reader: 'plain', count_bucket: '1-9', skipped_bucket: '0', list: 'none' },
  ],
  importAddedNothing: [
    'import_completed',
    { reader: 'plain', count_bucket: '0', skipped_bucket: '1-9', list: 'none' },
  ],
  tuneArchived: ['tune_archived', { tune_id: ID }],
  bulkArchived: ['bulk_edit_applied', { count_bucket: '1-9', action: 'archive', archived: true }],
  bulkUnarchived: [
    'bulk_edit_applied',
    { count_bucket: '1-9', action: 'archive', archived: false },
  ],
  bulkStatus: [
    'bulk_edit_applied',
    { count_bucket: '1-9', action: 'status', fields_changed: ['status'] },
  ],
  tunesAddedToList: ['tunes_added_to_list', { list_id: ID, count_bucket: '1-9' }],
  listCreatedWithTunes: ['list_created', { list_id: ID, count_bucket: '1-9' }],
  listCreatedEmpty: ['list_created', { list_id: ID, count_bucket: '0' }],
  listReordered: ['list_reordered', { list_id: ID }],
  linkRemoved: ['link_removed', { service: 'youtube', link_id: ID }],
  loopSet: ['loop_set', { recording_id: ID }],
  filteredArchived: ['catalog_filtered', { filter: 'archived' }],
  filteredStatus: ['catalog_filtered', { filter: 'status' }],
} satisfies Record<string, SentEvent>

type EventKey = keyof typeof EVENTS
const ALL = Object.keys(EVENTS) as EventKey[]

const UNLOCKS: Record<TipName, EventKey[]> = {
  tune_actions: ['tuneCreated', 'importAddedTunes'],
  list_order: ['tunesAddedToList', 'listCreatedWithTunes'],
  link_options: [],
  loops: [],
  archived_tunes: ['tuneArchived', 'bulkArchived'],
}

const ENDS: Record<TipName, EventKey[]> = {
  tune_actions: ['tuneArchived'],
  list_order: ['listReordered'],
  link_options: ['linkRemoved'],
  loops: ['loopSet'],
  archived_tunes: ['filteredArchived'],
}

describe.each(APP_TIPS)('%s', (tip) => {
  it('unlocks on exactly its events', () => {
    const unlocking = ALL.filter((key) => TIP_RULES[tip].unlocksOn(...EVENTS[key]))
    expect(unlocking).toEqual(UNLOCKS[tip])
  })

  it('ends on exactly its events', () => {
    const ending = ALL.filter((key) => TIP_RULES[tip].endsOn(...EVENTS[key]))
    expect(ending).toEqual(ENDS[tip])
  })
})

it('unlocks from the start exactly the tips that wait for no event', () => {
  const fromStart = APP_TIPS.filter((tip) => TIP_RULES[tip].unlockedFromStart)
  expect(fromStart).toEqual(['link_options', 'loops'])
})
