import { describe, expect, it } from 'vitest'
import { recordingRow } from '../../test/rows'
import type { RecordingView } from '../recordings/useRecordings'
import {
  groupLinkRecordingRows,
  linkRecordingRows,
  type LinkRecordingGroups,
  type LinkRecordingOrigin,
  type LinkRecordingRow,
} from './linkRecordingGroups'

const THIS_TUNE = 'forked-deer'
const BASE = Date.parse('2026-01-01T00:00:00Z')

function view(
  id: string,
  opts: {
    minutes: number
    tune?: { id: string; title: string }
    /** A tune id the row still stores though that tune is gone. */
    staleTuneId?: string
    label?: string
    place?: string
  },
): RecordingView {
  return {
    recording: recordingRow(id, {
      label: opts.label ?? null,
      tune_id: opts.tune?.id ?? opts.staleTuneId ?? null,
      added_at: new Date(BASE + opts.minutes * 60_000).toISOString(),
    }),
    file: undefined,
    tuneId: opts.tune?.id ?? null,
    tuneTitle: opts.tune?.title ?? null,
    tuneKey: null,
    holdsSplitAudio: false,
    shownPlace: opts.place ?? null,
  }
}

const forkedDeer = { id: THIS_TUNE, title: 'Forked Deer' }
const sallyAnn = { id: 'sally-ann', title: 'Sally Ann' }
const unfiled: LinkRecordingOrigin = { kind: 'unfiled' }
const fromSally: LinkRecordingOrigin = { kind: 'otherTune', tuneTitle: 'Sally Ann' }

// "id" for a row, "id@Tune" for one on another tune, with "+" once added this visit.
function summary(row: LinkRecordingRow): string {
  const tune = row.origin.kind === 'otherTune' ? `@${row.origin.tuneTitle}` : ''
  return `${row.view.recording.id}${tune}${row.added ? '+' : ''}`
}
const summarize = ({ notLinked, otherTunes }: LinkRecordingGroups) => ({
  notLinked: notLinked.map(summary),
  otherTunes: otherTunes.map(summary),
})

describe('Link Recording groups', () => {
  it.each<{
    rule: string
    views: RecordingView[]
    query?: string
    added?: [string, LinkRecordingOrigin][]
    expected: { notLinked: string[]; otherTunes: string[] }
  }>([
    {
      rule: "leaves out this tune's recordings",
      views: [view('mine', { minutes: 1, tune: forkedDeer }), view('loose', { minutes: 2 })],
      expected: { notLinked: ['loose'], otherTunes: [] },
    },
    {
      rule: 'puts unfiled recordings and those of a deleted tune under Not Linked',
      views: [view('loose', { minutes: 2 }), view('orphan', { minutes: 1, staleTuneId: 'gone' })],
      expected: { notLinked: ['loose', 'orphan'], otherTunes: [] },
    },
    {
      rule: "puts another tune's recordings under Linked to Other Tunes with that tune's title",
      views: [view('sally', { minutes: 1, tune: sallyAnn })],
      expected: { notLinked: [], otherTunes: ['sally@Sally Ann'] },
    },
    {
      rule: 'keeps a recording added this visit in the group it came from, marked added',
      views: [
        view('linked', { minutes: 3, tune: forkedDeer }),
        view('moved', { minutes: 2, tune: forkedDeer }),
        view('mine', { minutes: 1, tune: forkedDeer }),
      ],
      added: [
        ['linked', unfiled],
        ['moved', fromSally],
      ],
      expected: { notLinked: ['linked+'], otherTunes: ['moved@Sally Ann+'] },
    },
    {
      rule: 'orders each group newest added first, ties by id',
      views: [
        view('a', { minutes: 1 }),
        view('c', { minutes: 5 }),
        view('b', { minutes: 5 }),
        view('x', { minutes: 1, tune: sallyAnn }),
        view('y', { minutes: 9, tune: sallyAnn }),
      ],
      expected: { notLinked: ['c', 'b', 'a'], otherTunes: ['y@Sally Ann', 'x@Sally Ann'] },
    },
    {
      rule: 'matches a search by label and by place',
      views: [
        view('labeled', { minutes: 3, label: 'Porch jam' }),
        view('placed', { minutes: 2, place: 'Floyd Country Store' }),
        view('other', { minutes: 1 }),
      ],
      query: 'floyd',
      expected: { notLinked: ['placed'], otherTunes: [] },
    },
    {
      rule: "matches a search by the other tune's title, also after a move this visit",
      views: [
        view('moved', { minutes: 3, tune: forkedDeer }),
        view('sally', { minutes: 2, tune: sallyAnn }),
        view('loose', { minutes: 1 }),
      ],
      query: 'sally',
      added: [['moved', fromSally]],
      expected: { notLinked: [], otherTunes: ['moved@Sally Ann+', 'sally@Sally Ann'] },
    },
    {
      rule: "never matches a row added this visit by this tune's title",
      views: [
        view('linked', { minutes: 2, tune: forkedDeer }),
        view('moved', { minutes: 1, tune: forkedDeer }),
      ],
      query: 'forked',
      added: [
        ['linked', unfiled],
        ['moved', fromSally],
      ],
      expected: { notLinked: [], otherTunes: [] },
    },
    {
      rule: 'keeps every row for a blank query',
      views: [view('loose', { minutes: 2 }), view('sally', { minutes: 1, tune: sallyAnn })],
      query: '  ',
      expected: { notLinked: ['loose'], otherTunes: ['sally@Sally Ann'] },
    },
  ])('$rule', ({ views, query = '', added = [], expected }) => {
    const rows = linkRecordingRows(views, THIS_TUNE, new Map(added))
    expect(summarize(groupLinkRecordingRows(rows, query))).toEqual(expected)
  })
})
