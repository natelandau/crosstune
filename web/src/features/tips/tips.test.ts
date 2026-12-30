import { describe, expect, it } from 'vitest'
import { APP_TIPS, type SentEvent, type TipName } from '../../usage/events'
import { TIP_RULES } from './tips'

const ID = '3f0c1b52-8a7e-4d3a-9c11-2b6f5e0a7d44'

const IMPORT = {
  import_source: 'paste',
  reader: 'plain',
  merged_bucket: '1-9',
  skipped_bucket: '1-9',
  list: 'none',
} as const

/** One sample of every event a rule reads, and of near misses that must not count. */
const EVENTS = {
  tuneCreated: ['tune_created', { source: 'catalog', fields_set: [], tune_id: ID }],
  importAddedTunes: ['import_completed', { ...IMPORT, count_bucket: '1-9' }],
  importAddedNothing: ['import_completed', { ...IMPORT, count_bucket: '0' }],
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
  linkAdded: ['link_added', { service: 'youtube', via: 'paste', link_id: ID, tune_id: ID }],
  recordingSavedFiled: [
    'recording_saved',
    { duration_bucket: '30s-2m', filed: true, recording_id: ID, tune_id: ID },
  ],
  recordingSavedUnfiled: [
    'recording_saved',
    { duration_bucket: '30s-2m', filed: false, recording_id: ID },
  ],
  recordingFiled: [
    'recording_filed',
    { from: 'unfiled', origin: 'recorded', recording_id: ID, tune_id: ID },
  ],
  archiveRecordingSaved: [
    'archive_recording_saved',
    { source_archive: 'slippery_hill', recording_id: ID, tune_id: ID },
  ],
  recordingUnfiled: ['recording_unfiled', { origin: 'recorded', recording_id: ID }],
  statusChanged: ['tune_status_changed', { from: 'learning', to: 'known', tune_id: ID }],
  typeEdited: ['tune_edited', { fields_changed: ['tune_type'], tune_id: ID }],
  partsEdited: ['tune_edited', { fields_changed: ['part_structure'], tune_id: ID }],
  tuningEdited: ['tune_edited', { fields_changed: ['tuning'], tune_id: ID }],
  crookedEdited: ['tune_edited', { fields_changed: ['is_crooked'], tune_id: ID }],
  capoEdited: ['tune_edited', { fields_changed: ['capo'], tune_id: ID }],
  timeSignatureEdited: ['tune_edited', { fields_changed: ['time_signature'], tune_id: ID }],
  genreEdited: ['tune_edited', { fields_changed: ['genre'], tune_id: ID }],
  notesEdited: ['tune_edited', { fields_changed: ['notes'], tune_id: ID }],
} satisfies Record<string, SentEvent>

type EventKey = keyof typeof EVENTS
const ALL = Object.keys(EVENTS) as EventKey[]

const UNLOCKS: Record<TipName, EventKey[]> = {
  tune_actions: ['tuneCreated', 'importAddedTunes'],
  list_order: ['tunesAddedToList', 'listCreatedWithTunes'],
  loops: [],
  archived_tunes: ['tuneArchived', 'bulkArchived'],
  tune_details: [],
  recording_actions: [
    'linkAdded',
    'recordingSavedFiled',
    'recordingFiled',
    'archiveRecordingSaved',
  ],
}

const ENDS: Record<TipName, EventKey[]> = {
  tune_actions: ['tuneArchived'],
  list_order: ['listReordered'],
  loops: ['loopSet'],
  archived_tunes: ['filteredArchived'],
  tune_details: [
    'statusChanged',
    'typeEdited',
    'tuningEdited',
    'capoEdited',
    'timeSignatureEdited',
    'genreEdited',
  ],
  recording_actions: [],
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
  expect(fromStart).toEqual(['loops', 'tune_details'])
})
