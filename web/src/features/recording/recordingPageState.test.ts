import { describe, expect, it } from 'vitest'
import { recordingRow } from '../../test/rows'
import { recordingDateLabel } from '../../text/format'
import type { RecordingView } from '../recordings/useRecordings'
import { entryOf, recordingPageHeading, reportedEntry } from './recordingPageState'

describe('entryOf', () => {
  it('is empty for an address reached without an open', () => {
    expect(entryOf(null)).toEqual({})
    expect(entryOf({ other: true })).toEqual({})
  })

  it('reads the open an opener asked for', () => {
    expect(
      entryOf({ recordingPage: { id: 'o1', from: '/tunes/t1', source: 'list', tab: 'practice' } }),
    ).toEqual({ id: 'o1', from: '/tunes/t1', source: 'list', tab: 'practice' })
  })

  it('drops what it does not know', () => {
    expect(entryOf({ recordingPage: { id: 7, source: 'elsewhere', tab: 'details' } })).toEqual({})
  })

  it('keeps who opened a reported entry and from where, and drops its source and tab', () => {
    const reported = reportedEntry({
      id: 'o1',
      from: '/tunes/t1',
      source: 'list',
      tab: 'practice',
    })
    expect(entryOf(reported)).toEqual({ id: 'o1', from: '/tunes/t1', reported: true })
    expect(entryOf({ recordingPage: { reported: true, source: 'list', tab: 'practice' } })).toEqual(
      { reported: true },
    )
  })
})

describe('recordingPageHeading', () => {
  const viewOf = (label: string | null): RecordingView => ({
    recording: recordingRow('r1', {
      tune_id: 't1',
      label,
      recorded_at: '2026-09-24T19:42:00.000Z',
    }),
    file: undefined,
    tuneId: 't1',
    tuneTitle: 'Old Joe Clark',
    tuneKey: 'D',
    holdsSplitAudio: false,
  })

  it('subtitle is the length when the title is the date', () => {
    const unnamed = recordingPageHeading(viewOf(null), 52_000)
    expect(unnamed.title).not.toContain('Old Joe Clark')
    expect(unnamed.subtitle).toBe('0:52')
    const named = viewOf('Fast version')
    expect(recordingPageHeading(named, 52_000)).toEqual({
      title: 'Fast version',
      subtitle: `${recordingDateLabel(named.recording)} · 0:52`,
    })
  })
})
