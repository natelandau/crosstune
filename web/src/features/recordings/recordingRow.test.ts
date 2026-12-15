import { describe, expect, it } from 'vitest'
import { TOMBSTONE_URL } from '../../api/vocabulary'
import { PROVIDER_LABELS } from '../../constants'
import type { StorageUsage } from '../../db/meta'
import type { RecordingFile } from '../../db/recordings'
import type { LocalRecording } from '../../db/types'
import { recordingFile, recordingRow } from '../../test/rows'
import { MAX_RECORDING_MS } from '../../domain/recordingLimits'
import {
  MUST_SPLIT,
  MUST_SPLIT_FREE,
  PROCESS_FAILED,
  SPLIT_FAILED,
  UPLOAD_FAILED,
  WAITING_TO_UPLOAD,
} from '../../text/format'
import type { RecordingView } from './useRecordings'
import {
  bulkDeleteQuestion,
  DELETE_SYNCED_NOTE,
  DELETE_UNSYNCED_NOTE,
  isWebUrl,
  originLabel,
  originLink,
  recordingMeta,
  recordingTitle,
  retryKind,
  rowControl,
  titleIsDate,
} from './recordingRow'
import { OVER_FREE_LIMIT, WAITS_FOR_ROOM } from './recordingCopy'
import {
  DELETE_RECORDINGS_SYNCED_NOTE,
  DELETE_RECORDINGS_UNSYNCED_NOTE,
  deleteRecordingsTitle,
  heldRecordingsLine,
} from './recordingsCopy'

function view(
  overrides: {
    recording?: Partial<LocalRecording>
    file?: RecordingFile | undefined
    tuneId?: string | null
    tuneTitle?: string | null
  } = {},
): RecordingView {
  return {
    recording: recordingRow('r1', overrides.recording),
    file: overrides.file,
    tuneId: overrides.tuneId ?? null,
    tuneTitle: overrides.tuneTitle ?? null,
    tuneKey: null,
    holdsSplitAudio: false,
  }
}

/** The meta line on a plan that splits recordings, unless `options` says otherwise. */
const metaFor = (
  shown: Parameters<typeof recordingMeta>[0],
  storage: StorageUsage | null,
  options: Partial<Parameters<typeof recordingMeta>[2]> = {},
) => recordingMeta(shown, storage, { splits: true, ...options })

describe('recordingTitle', () => {
  it('uses the label when the view has one', () => {
    expect(
      recordingTitle(view({ recording: { label: 'Jam recording' }, tuneTitle: 'Cluck Old Hen' })),
    ).toBe('Jam recording')
  })

  it('uses the tune title when there is no label and no heading names the tune', () => {
    expect(recordingTitle(view({ recording: { label: null }, tuneTitle: 'Cluck Old Hen' }))).toBe(
      'Cluck Old Hen',
    )
  })

  it('skips the tune title under a heading that already names the tune', () => {
    const recordedAt = '2026-03-14T20:05:00.000Z'
    expect(
      recordingTitle(
        view({ recording: { label: null, recorded_at: recordedAt }, tuneTitle: 'Cluck Old Hen' }),
        { tuneNamedAbove: true },
      ),
    ).toBe('Recording, Mar 14, 2026, 8:05 PM')
  })

  it('keeps the label under a heading that already names the tune', () => {
    expect(
      recordingTitle(view({ recording: { label: 'Jam recording' }, tuneTitle: 'Cluck Old Hen' }), {
        tuneNamedAbove: true,
      }),
    ).toBe('Jam recording')
  })

  it('titles an untitled recording with an unknown recorded date by when it was added', () => {
    expect(
      recordingTitle(
        view({
          recording: {
            label: null,
            added_at: '2026-10-04T15:00:00.000Z',
            recorded_at: null,
            recorded_precision: null,
          },
        }),
      ),
    ).toBe('Recording, Oct 4, 2026')
  })

  it('titles an untitled recording with a partial recorded date at its precision', () => {
    expect(
      recordingTitle(
        view({
          recording: {
            label: null,
            recorded_at: '1937-01-01T00:00:00.000Z',
            recorded_precision: 'year',
          },
        }),
      ),
    ).toBe('Recording, 1937')
  })

  it('falls back to Recording, <date> when there is neither', () => {
    // A literal string, not derived from the module's own formatter, so a format regression
    // in the title's date cannot pass silently. vitest.config.ts pins TZ so this reads the same
    // wherever the suite runs.
    const recordedAt = '2026-03-14T20:05:00.000Z'
    expect(recordingTitle(view({ recording: { label: null, recorded_at: recordedAt } }))).toBe(
      'Recording, Mar 14, 2026, 8:05 PM',
    )
  })
})

describe('a label of only spaces', () => {
  it('falls through to the tune title, and counts as no label', () => {
    const spaces = view({ recording: { label: '   ' }, tuneTitle: 'Cluck Old Hen' })
    expect(recordingTitle(spaces)).toBe('Cluck Old Hen')
    expect(titleIsDate(spaces)).toBe(false)
    expect(titleIsDate(view({ recording: { label: '   ' } }))).toBe(true)
  })
})

describe('titleIsDate', () => {
  it('is true only when the title falls through to the date', () => {
    expect(titleIsDate(view({ recording: { label: null } }))).toBe(true)
    expect(titleIsDate(view({ recording: { label: null }, tuneTitle: 'Cluck Old Hen' }))).toBe(
      false,
    )
    expect(
      titleIsDate(view({ recording: { label: null }, tuneTitle: 'Cluck Old Hen' }), {
        tuneNamedAbove: true,
      }),
    ).toBe(true)
    expect(titleIsDate(view({ recording: { label: 'Jam recording' } }))).toBe(false)
  })
})

describe('originLabel', () => {
  it('names an import source and leaves an own recording unnamed', () => {
    expect(originLabel('slippery_hill')).toBe(PROVIDER_LABELS.slippery_hill)
    expect(originLabel('own')).toBeNull()
    expect(originLabel('future_site')).toBe(PROVIDER_LABELS.other)
  })
})

describe('isWebUrl', () => {
  it('takes only an http or https page', () => {
    expect(isWebUrl('https://www.slippery-hill.com/content/x')).toBe(true)
    expect(isWebUrl('http://example.com')).toBe(true)
    expect(isWebUrl('javascript:alert(1)')).toBe(false)
    expect(isWebUrl('file:///etc/passwd')).toBe(false)
    expect(isWebUrl('data:text/html,hi')).toBe(false)
    expect(isWebUrl('not a url')).toBe(false)
    expect(isWebUrl('')).toBe(false)
  })
})

describe('originLink', () => {
  it('links an import to its page on the site it came from', () => {
    const url = 'https://www.slippery-hill.com/content/x'
    expect(originLink({ origin: 'slippery_hill', origin_url: url })).toEqual({
      site: 'Slippery-Hill',
      url,
    })
  })

  it('offers no link for a script, a page that is not a URL, none, or an own recording', () => {
    expect(originLink({ origin: 'slippery_hill', origin_url: TOMBSTONE_URL })).toBeNull()
    expect(originLink({ origin: 'slippery_hill', origin_url: 'javascript:alert(1)' })).toBeNull()
    expect(originLink({ origin: 'slippery_hill', origin_url: 'garbage' })).toBeNull()
    expect(originLink({ origin: 'slippery_hill', origin_url: null })).toBeNull()
    expect(originLink({ origin: 'own', origin_url: 'https://example.com' })).toBeNull()
  })
})

describe('recordingMeta', () => {
  it('says a local-only recording waits on this device in place of its status', () => {
    const result = metaFor(view({ recording: { duration_ms: 42_000 } }), null, {
      localOnly: true,
    })
    expect(result).toEqual(['0:42', WAITS_FOR_ROOM])
  })

  it('says a recording the plan holds back is over the free limit, after its length', () => {
    const result = metaFor(view({ recording: { duration_ms: 3_000 } }), null, {
      heldBack: true,
      dateInTitle: true,
    })
    expect(result).toEqual(['0:03', OVER_FREE_LIMIT])
  })

  it('names no site for an imported recording', () => {
    const result = metaFor(
      view({
        recording: {
          origin: 'slippery_hill',
          origin_url: 'https://www.slippery-hill.com/recording/1',
          source: 'import',
          duration_ms: 192_000,
        },
      }),
      null,
      { dateInTitle: true },
    )
    expect(result).toEqual(['3:12'])
  })

  it('shows when a recording was added under Date added', () => {
    const result = metaFor(
      view({
        recording: {
          duration_ms: 42_000,
          added_at: '2026-10-04T15:00:00.000Z',
          recorded_at: '1937-01-01T00:00:00.000Z',
          recorded_precision: 'year',
        },
      }),
      null,
      { sort: 'added' },
    )
    expect(result).toEqual(['0:42', 'Added Oct 4, 2026'])
  })

  it('shows the recorded date, or when it was added if unknown, under Date recorded', () => {
    const added_at = '2026-10-04T15:00:00.000Z'
    const known = metaFor(
      view({
        recording: {
          added_at,
          recorded_at: '1998-05-01T00:00:00.000Z',
          recorded_precision: 'month',
        },
      }),
      null,
      { sort: 'recorded' },
    )
    expect(known).toEqual(['May 1998'])
    const unknown = metaFor(
      view({ recording: { added_at, recorded_at: null, recorded_precision: null } }),
      null,
      { sort: 'recorded' },
    )
    expect(unknown).toEqual(['Added Oct 4, 2026'])
  })

  it('keeps the added date under Date added when the title shows the recorded date', () => {
    const result = metaFor(
      view({
        recording: {
          added_at: '2026-10-04T15:00:00.000Z',
          recorded_at: '1937-01-01T00:00:00.000Z',
          recorded_precision: 'year',
        },
      }),
      null,
      { dateInTitle: true, sort: 'added' },
    )
    expect(result).toEqual(['Added Oct 4, 2026'])
  })

  it('leaves the added date out under Date added when the title already shows it', () => {
    const result = metaFor(
      view({ recording: { recorded_at: null, recorded_precision: null } }),
      null,
      { dateInTitle: true, sort: 'added' },
    )
    expect(result).toEqual([])
  })

  it('leaves the date out when the title already carries it', () => {
    const result = metaFor(view({ recording: { duration_ms: 42_000, state: 'ready' } }), null, {
      dateInTitle: true,
    })
    expect(result).toEqual(['0:42'])
  })

  it('keeps a status when the title carries the date', () => {
    const result = metaFor(view({ recording: { state: 'processing' } }), null, {
      dateInTitle: true,
    })
    expect(result).toContain('Processing')
  })

  it('orders duration then the date for a ready recording with nothing else to say', () => {
    const recordedAt = '2026-03-14T20:05:00.000Z'
    const result = metaFor(
      view({ recording: { duration_ms: 42_000, state: 'ready', recorded_at: recordedAt } }),
      null,
    )
    expect(result).toEqual(['0:42', 'Mar 14, 2026, 8:05 PM'])
  })

  it('adds a waiting status and its failed tries for a captured file', () => {
    const result = metaFor(
      view({
        recording: { duration_ms: 42_000 },
        file: recordingFile('r1', { local_state: 'captured', upload_attempts: 2 }),
      }),
      null,
    )
    expect(result).toEqual(['0:42', WAITING_TO_UPLOAD, '2 failed tries'])
  })

  it('adds the storage label for a blocked upload when storage usage is known', () => {
    const storage: StorageUsage = {
      used_bytes: 1_000_000,
      quota_bytes: 2_000_000,
      max_file_bytes: 500_000,
    }
    const result = metaFor(
      view({ file: recordingFile('r1', { local_state: 'blocked_quota' }) }),
      storage,
    )
    expect(result).toContain('1\u00A0MB of 2\u00A0MB used')
  })

  it('omits the storage label for a blocked upload when storage usage is unknown', () => {
    const result = metaFor(
      view({ file: recordingFile('r1', { local_state: 'blocked_quota' }) }),
      null,
    )
    expect(result.some((part) => part.includes('used'))).toBe(false)
  })

  it('says Processing for a recording the server is still transcoding', () => {
    const result = metaFor(view({ recording: { state: 'processing' } }), null)
    expect(result).toContain('Processing')
  })

  it("says Couldn't process for a recording the server failed to transcode", () => {
    const result = metaFor(view({ recording: { state: 'failed' } }), null)
    expect(result).toContain(PROCESS_FAILED)
  })

  it('leaves out the failed tries count for a refused upload', () => {
    const result = metaFor(
      view({ file: recordingFile('r1', { local_state: 'failed_upload', upload_attempts: 3 }) }),
      null,
    )
    expect(result).toEqual([UPLOAD_FAILED])
  })

  it('a large unsplit recording shows the must-split text', () => {
    const storage: StorageUsage = { used_bytes: 0, quota_bytes: 2_000_000, max_file_bytes: 500 }
    const file = recordingFile('r1', { local_duration_ms: 60_000, bytes: 501 })
    expect(metaFor(view({ file }), storage)).toContain(MUST_SPLIT)
    expect(metaFor(view({ file: { ...file, bytes: 500 } }), storage)).not.toContain(MUST_SPLIT)
  })

  it('a long unsplit recording shows the must-split text', () => {
    const file = recordingFile('r1', { local_duration_ms: MAX_RECORDING_MS + 1000 })
    expect(metaFor(view({ file }), null)).toContain(MUST_SPLIT)
    expect(metaFor(view({ file }), null, { splits: false })).toContain(MUST_SPLIT_FREE)
    const split = view({ file, recording: { split_id: 's1', split_size: 2 } })
    expect(metaFor(split, null)).not.toContain(MUST_SPLIT)
  })

  it('a failed piece shows The piece could not be split.', () => {
    const piece = view({ recording: { state: 'failed', split_from_id: 'p0' } })
    expect(metaFor(piece, null)).toContain(SPLIT_FAILED)
  })
})

describe('rowControl', () => {
  it('offers play for a held blob', () => {
    const result = rowControl(view({ file: recordingFile('r1', { blob: new Blob(['x']) }) }), {
      loaded: false,
      downloading: false,
    })
    expect(result).toBe('play')
  })

  it('offers close for the loaded item', () => {
    const result = rowControl(view({ recording: { state: 'processing' } }), {
      loaded: true,
      downloading: false,
    })
    expect(result).toBe('close')
  })

  it('lets loaded beat a held blob', () => {
    const result = rowControl(view({ file: recordingFile('r1', { blob: new Blob(['x']) }) }), {
      loaded: true,
      downloading: false,
    })
    expect(result).toBe('close')
  })

  it('offers download when the server holds it and this device does not', () => {
    const result = rowControl(view({ recording: { state: 'ready' } }), {
      loaded: false,
      downloading: false,
    })
    expect(result).toBe('download')
  })

  it('shows downloading while a fetch is in flight', () => {
    const result = rowControl(view({ recording: { state: 'ready' } }), {
      loaded: false,
      downloading: true,
    })
    expect(result).toBe('downloading')
  })

  it('offers nothing while the server is still preparing it', () => {
    const result = rowControl(view({ recording: { state: 'processing' } }), {
      loaded: false,
      downloading: false,
    })
    expect(result).toBe('none')
  })

  it('ignores a stale downloading file state once the server has failed the recording', () => {
    const result = rowControl(
      view({
        recording: { state: 'failed' },
        file: recordingFile('r1', { local_state: 'downloading' }),
      }),
      { loaded: false, downloading: true },
    )
    expect(result).toBe('none')
  })
})

describe('retryKind', () => {
  it('asks for an upload retry when the local upload failed', () => {
    expect(
      retryKind(
        view({
          file: recordingFile('r1', { local_state: 'failed_upload' }),
        }),
      ),
    ).toBe('upload')
  })

  it('asks for an upload retry when a captured file has failed attempts', () => {
    expect(
      retryKind(
        view({
          file: recordingFile('r1', { local_state: 'captured', upload_attempts: 1 }),
        }),
      ),
    ).toBe('upload')
  })

  it('asks for a transcode retry when the server failed to process it', () => {
    expect(retryKind(view({ recording: { state: 'failed' } }))).toBe('transcode')
  })

  it('lets a stuck upload beat a server failure asking for the same row', () => {
    expect(
      retryKind(
        view({
          recording: { state: 'failed' },
          file: recordingFile('r1', { local_state: 'failed_upload' }),
        }),
      ),
    ).toBe('upload')
  })

  it('asks for nothing when the row is not stuck', () => {
    expect(
      retryKind(
        view({
          recording: { state: 'ready' },
          file: recordingFile('r1', { local_state: 'captured' }),
        }),
      ),
    ).toBeNull()
  })
})

describe('bulkDeleteQuestion', () => {
  const synced = () => view()
  const unsynced = () =>
    view({
      recording: { state: 'pending_upload' },
      file: recordingFile('r1', { local_state: 'captured' }),
    })

  it.each([
    { name: 'one synced', views: [synced()], note: DELETE_SYNCED_NOTE, held: 0 },
    { name: 'one not uploaded', views: [unsynced()], note: DELETE_UNSYNCED_NOTE, held: 0 },
    {
      name: 'several synced',
      views: [synced(), synced()],
      note: DELETE_RECORDINGS_SYNCED_NOTE,
      held: 0,
    },
    {
      name: 'one not uploaded among several',
      views: [synced(), unsynced()],
      note: DELETE_RECORDINGS_UNSYNCED_NOTE,
      held: 0,
    },
    { name: 'one held', views: [synced(), synced()], note: DELETE_RECORDINGS_SYNCED_NOTE, held: 1 },
    {
      name: 'several held and one not uploaded',
      views: [unsynced(), synced(), synced()],
      note: DELETE_RECORDINGS_UNSYNCED_NOTE,
      held: 2,
    },
  ])('words the question for $name', ({ views, note, held }) => {
    expect(bulkDeleteQuestion(views, held)).toEqual({
      title: deleteRecordingsTitle(views.length),
      message: held > 0 ? `${note} ${heldRecordingsLine(held)}` : note,
    })
  })

  it.each([
    { n: 1, singular: true },
    { n: 3, singular: false },
  ])('counts $n in the title and held line as one or several', ({ n, singular }) => {
    expect(/\b1 recording\?/.test(deleteRecordingsTitle(n))).toBe(singular)
    expect(heldRecordingsLine(n).startsWith('1 is ')).toBe(singular)
    expect(heldRecordingsLine(n).startsWith(`${n} are `)).toBe(!singular)
  })
})
