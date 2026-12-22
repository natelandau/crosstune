import { expect, it } from 'vitest'
import type { Instrument } from '../../api/vocabulary'
import type { LocalRecording } from '../../db/types'
import { capoLabel, tuningLabel } from '../../domain/instruments'
import { recordingRow } from '../../test/rows'
import { spokenKey } from '../../ui/keyName'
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

const NONE_PLAYED: ReadonlySet<Instrument> = new Set()

const rowsOf = (view: RecordingView) =>
  recordingRows(view, { openTune: () => {}, played: NONE_PLAYED })

it('leaves tunings out until the instruments played are read, so none changes its name', () => {
  const view = viewOf(null, { tunings: { five_string_banjo: { tuning: 'gDGBD', capo: 2 } } })
  const rows = recordingRows(view, { openTune: () => {}, played: undefined })
  expect(rows.map((row) => row.id)).toEqual(['recorded', 'players'])
})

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

it.each([
  { case: 'a key', extra: { key: 'D' }, text: 'D', spoken: spokenKey('D') },
  {
    case: 'a key and a mode',
    extra: { key: 'D', mode: 'major' },
    text: 'D major',
    spoken: `${spokenKey('D')} major`,
  },
  {
    case: 'a key and the mode other',
    extra: { key: 'D', mode: 'other' },
    text: 'D',
    spoken: spokenKey('D'),
  },
  { case: 'a mode and no key', extra: { mode: 'dorian' }, text: 'dorian', spoken: undefined },
  { case: 'only the mode other', extra: { mode: 'other' }, text: undefined, spoken: undefined },
])('the Key row shows $case as a tune does', ({ extra, text, spoken }) => {
  const key = rowsOf(viewOf(null, extra)).find((row) => row.id === 'key')
  expect({ text: key?.text, spoken: key?.spokenText }).toEqual({ text, spoken })
})

it.each([
  { case: 'no link', url: null, link: undefined },
  { case: 'a web address', url: 'http://example.com/a', link: 'http://example.com/a' },
  { case: 'an address with no scheme', url: 'example.com/a', link: 'https://example.com/a' },
  { case: 'an address that is not a web page', url: 'javascript:alert(1)', link: undefined },
  { case: 'an address of another scheme', url: 'ftp://example.com/a', link: undefined },
  { case: 'a host and port', url: 'example.com:8080/x', link: 'https://example.com:8080/x' },
  { case: 'text that is no address', url: 'not a link', link: undefined },
])('the Source row opens $case', ({ url, link }) => {
  const source = rowsOf(viewOf(null, { source_name: 'Slippery-Hill', source_url: url })).find(
    (row) => row.id === 'source',
  )
  expect(source?.link?.url).toBe(link)
})

it.each<{
  case: string
  extra: Partial<LocalRecording>
  instruments?: Instrument[]
  addable: string[]
}>([
  { case: 'empty', extra: {}, addable: ['key', 'source'] },
  { case: 'with a key', extra: { key: 'D' }, addable: ['source'] },
  { case: 'with only a mode', extra: { mode: 'major' }, addable: ['source'] },
  { case: 'with only the mode other', extra: { mode: 'other' }, addable: ['key', 'source'] },
  { case: 'with a source', extra: { source_name: 'Slippery-Hill' }, addable: ['key'] },
  { case: 'with both', extra: { key: 'D', source_name: 'Slippery-Hill' }, addable: [] },
  {
    case: 'empty, for two instruments',
    extra: {},
    instruments: ['violin', 'five_string_banjo'],
    addable: ['key', 'tuning:violin', 'tuning:five_string_banjo', 'source'],
  },
  {
    case: 'with a violin tuning, for two instruments',
    extra: { tunings: { violin: { tuning: 'GDAD' } } },
    instruments: ['violin', 'five_string_banjo'],
    addable: ['key', 'tuning:five_string_banjo', 'source'],
  },
  {
    case: 'with only a capo on an instrument not played',
    extra: { tunings: { guitar: { capo: 2 } } },
    instruments: ['violin'],
    addable: ['key', 'tuning:violin', 'tuning:guitar', 'source'],
  },
])(
  'Add Detail offers the details a recording $case leaves empty',
  ({ extra, instruments = [], addable }) => {
    const offered = addableRecordingDetails(recordingRow('r1', extra), new Set(instruments))
    expect(offered).toEqual(addable)
  },
)

it.each([
  { case: 'no tunings', tunings: {}, rows: [] },
  {
    case: 'a violin tuning, whatever the musician plays',
    tunings: { violin: { tuning: 'GDAD' } },
    rows: [['tuning:violin', tuningLabel('violin', NONE_PLAYED), 'GDAD']],
  },
  {
    case: 'a banjo capo as a row of its own',
    tunings: { five_string_banjo: { tuning: 'gDGBD', capo: 2 } },
    rows: [
      ['tuning:five_string_banjo', tuningLabel('five_string_banjo', NONE_PLAYED), 'gDGBD'],
      ['capo:five_string_banjo', capoLabel('five_string_banjo', NONE_PLAYED), '2'],
    ],
  },
  {
    case: 'an unknown instrument and an entry that is not an object',
    tunings: { hurdy_gurdy: { tuning: 'GDAD' }, violin: 'GDAD' },
    rows: [],
  },
])('tuning rows for $case', ({ tunings, rows }) => {
  // A pulled row can hold what this client's types do not allow.
  const extra = { key: 'D', source_name: 'Slippery-Hill', tunings } as Partial<LocalRecording>
  const shown = rowsOf(viewOf(null, extra))
  expect(shown.map((row) => row.id)).toEqual([
    'recorded',
    'players',
    'key',
    ...rows.map(([id]) => id),
    'source',
  ])
  expect(
    shown.filter((row) => row.id.includes(':')).map((row) => [row.id, row.label, row.text]),
  ).toEqual(rows)
})
