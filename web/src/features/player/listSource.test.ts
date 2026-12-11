import { describe, expect, it } from 'vitest'
import type { RecordingState } from '../../api/vocabulary'
import {
  playlistReport,
  playlistSource,
  type PlaylistChoice,
  type PlaylistEntry,
  type PlaylistRecording,
} from './listSource'

// The order a list chooses in, and which rows count, are the shared cases in
// fixtures/list-source. These cover what can play now on this client.

const TUNE = 'tune-1'

function rec(
  id: string,
  extra: Partial<{ tune_id: string; deleted_at: string | null; state: RecordingState }> = {},
): PlaylistRecording {
  return { id, tune_id: TUNE, deleted_at: null, state: 'ready', ...extra }
}

function entry(input: Partial<PlaylistEntry> = {}): PlaylistEntry {
  return {
    tuneId: TUNE,
    pin: { recordingId: null, linkId: null },
    recordings: [],
    links: [],
    ...input,
  }
}

const held =
  (...ids: string[]) =>
  (id: string) =>
    ids.includes(id)

function choice(input: Partial<PlaylistChoice>): PlaylistChoice {
  return {
    online: true,
    hasAudio: held(),
    plays: () => true,
    embeds: () => true,
    playsFullSong: () => false,
    playFirst: 'recordings',
    ...input,
  }
}

describe('playlistSource', () => {
  it('falls through from a pinned recording without audio offline to one with audio', () => {
    const result = playlistSource({
      ...entry({
        pin: { recordingId: 'r1', linkId: null },
        recordings: [rec('r1'), rec('r2'), rec('r3')],
      }),
      ...choice({ online: false, hasAudio: held('r3') }),
    })
    expect(result).toEqual({ kind: 'recording', id: 'r3' })
  })

  it('skips offline when no recording has its audio on this device', () => {
    const result = playlistSource({
      ...entry({ recordings: [rec('r1')] }),
      ...choice({ online: false }),
    })
    expect(result).toBeNull()
  })

  it('skips online when no recording has audio the server can send', () => {
    const result = playlistSource({
      ...entry({ recordings: [rec('r1', { state: 'pending_upload' })] }),
      ...choice({}),
    })
    expect(result).toBeNull()
  })

  it('skips a tune whose recordings the plan does not play, even with audio here', () => {
    const result = playlistSource({
      ...entry({ recordings: [rec('r1')] }),
      ...choice({ plays: () => false, hasAudio: held('r1') }),
    })
    expect(result).toBeNull()
  })
})

describe('playlistReport', () => {
  it('lists the playable tunes in list order', () => {
    const report = playlistReport(
      [
        entry({ tuneId: 'a', recordings: [rec('ra', { tune_id: 'a' })] }),
        entry({ tuneId: 'b' }),
        entry({ tuneId: 'c' }),
        entry({ tuneId: 'd', recordings: [rec('rd', { tune_id: 'd' })] }),
        entry({ tuneId: 'e', recordings: [rec('re', { tune_id: 'e' })] }),
      ],
      choice({ online: false, hasAudio: held('ra', 'rd') }),
    )
    expect(report).toEqual({
      playable: ['a', 'd'],
      total: 5,
    })
  })

  it('reports nothing playable when offline with no audio on this device', () => {
    const report = playlistReport(
      [
        entry({ tuneId: 'a', recordings: [rec('ra', { tune_id: 'a' })] }),
        entry({ tuneId: 'b', recordings: [rec('rb', { tune_id: 'b' })] }),
      ],
      choice({ online: false }),
    )
    expect(report.playable).toEqual([])
    expect(report.total).toBe(2)
  })
})
