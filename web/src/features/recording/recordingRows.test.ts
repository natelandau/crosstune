import { expect, it } from 'vitest'
import type { LocalRecording } from '../../db/types'
import { recordingRow } from '../../test/rows'
import type { RecordingView } from '../recordings/useRecordings'
import { addableRecordingDetails, recordingRows } from './recordingRows'

const viewOf = (tuneId: string | null, extra: Partial<LocalRecording> = {}): RecordingView => ({
  recording: recordingRow('r1', { tune_id: tuneId, ...extra }),
  file: undefined,
  tuneId,
  tuneTitle: tuneId ? 'Old Joe Clark' : null,
  tuneKey: null,
  holdsSplitAudio: false,
})

const rowsOf = (view: RecordingView) => recordingRows(view, { openTune: () => {} })

it.each([
  { case: 'filed', tuneId: 't1', extra: {}, ids: ['tune', 'recorded', 'players'] },
  { case: 'unfiled', tuneId: null, extra: {}, ids: ['recorded', 'players'] },
  { case: 'with a key', tuneId: null, extra: { key: 'D' }, ids: ['recorded', 'players', 'key'] },
  {
    case: 'with a source',
    tuneId: null,
    extra: { source_name: 'Slippery-Hill' },
    ids: ['recorded', 'players', 'source'],
  },
  {
    case: 'with every detail',
    tuneId: 't1',
    extra: { key: 'D', source_name: 'Slippery-Hill' },
    ids: ['tune', 'recorded', 'players', 'key', 'source'],
  },
])('a recording $case shows its rows in order', ({ tuneId, extra, ids }) => {
  expect(rowsOf(viewOf(tuneId, extra)).map((row) => row.id)).toEqual(ids)
})

it('shows each player as a name, and no names while there are none', () => {
  const players = (names: string[]) =>
    rowsOf(viewOf(null, { player_names: names })).find((row) => row.id === 'players')?.names
  expect(players([])).toEqual([])
  expect(players(['Bruce Molsky', 'Rayna Gellert'])).toEqual(['Bruce Molsky', 'Rayna Gellert'])
})

it.each([
  { case: 'no link', url: null, link: undefined },
  { case: 'a web address', url: 'http://example.com/a', link: 'http://example.com/a' },
  { case: 'an address with no scheme', url: 'example.com/a', link: 'https://example.com/a' },
  { case: 'an address that is not a web page', url: 'javascript:alert(1)', link: undefined },
  { case: 'text that is no address', url: 'not a link', link: undefined },
])('the Source row opens $case', ({ url, link }) => {
  const source = rowsOf(viewOf(null, { source_name: 'Slippery-Hill', source_url: url })).find(
    (row) => row.id === 'source',
  )
  expect(source?.link?.url).toBe(link)
})

it.each([
  { case: 'empty', extra: {}, addable: ['key', 'source'] },
  { case: 'with a key', extra: { key: 'D' }, addable: ['source'] },
  { case: 'with a source', extra: { source_name: 'Slippery-Hill' }, addable: ['key'] },
  { case: 'with both', extra: { key: 'D', source_name: 'Slippery-Hill' }, addable: [] },
])('Add Detail offers the details a recording $case leaves empty', ({ extra, addable }) => {
  expect(addableRecordingDetails(recordingRow('r1', extra))).toEqual(addable)
})
