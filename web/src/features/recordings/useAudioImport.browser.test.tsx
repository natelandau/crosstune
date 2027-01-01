import * as Sentry from '@sentry/react'
import { renderHook } from '@testing-library/react'
import type { ReactNode } from 'react'
import { recordingAnalytics } from '../../usage/testing'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { PlayingRecordingsProvider } from '../../billing/PlayingRecordingsProvider'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { dataProviders } from '../../test/providers'
import { entitlementRow, oldestRecordings, recordingRow } from '../../test/rows'
import { ConfirmProvider } from '../../ui/Confirm'
import { ToastProvider } from '../../ui/Toast'
import { notAdded } from '../plan/planCopy'
import { EMPTY_FILE_ERROR, NOT_AUDIO_ERROR, refusedFile } from './addAudioFiles'
import { useAudioImport } from './useAudioImport'

vi.mock('@sentry/react', { spy: true })

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
  vi.mocked(Sentry.captureException).mockReset()
})

function setup() {
  const onError = vi.fn<(message: string | null) => void>()
  const analytics = recordingAnalytics()
  const Data = dataProviders({ db, analytics })
  const wrapper = ({ children }: { children: ReactNode }) => (
    <Data>
      <ConfirmProvider>
        <ToastProvider>
          <PlayingRecordingsProvider>{children}</PlayingRecordingsProvider>
        </ToastProvider>
      </ConfirmProvider>
    </Data>
  )
  const { result, unmount } = renderHook(
    () => ({ importFiles: useAudioImport(null, onError), room: usePlayingRecordings().room }),
    { wrapper },
  )
  return { importFiles: result.current.importFiles, onError, analytics, result, unmount }
}

const audio = (name: string) => new File([name], name, { type: 'audio/mp4' })

describe('useAudioImport', () => {
  it('clears the last refusal, then reports a file that is not audio', async () => {
    const { importFiles, onError } = setup()
    await importFiles([new File(['notes'], 'notes.txt', { type: 'text/plain' })])
    expect(onError.mock.calls).toEqual([[null], [NOT_AUDIO_ERROR]])
    expect(await db.recordings.count()).toBe(0)
  })

  it('names the first refused file of several', async () => {
    const { importFiles, onError } = setup()
    await importFiles([
      new File([], 'empty.m4a', { type: 'audio/mp4' }),
      new File(['notes'], 'notes.txt', { type: 'text/plain' }),
    ])
    expect(onError).toHaveBeenLastCalledWith(refusedFile('empty.m4a', EMPTY_FILE_ERROR))
  })

  it('sends audio_imported once per format with the count bucket', async () => {
    const { importFiles, analytics } = setup()
    await importFiles([
      new File(['a'], 'one.m4a', { type: 'audio/mp4' }),
      new File(['b'], 'two.m4a', { type: 'audio/mp4' }),
      new File(['c'], 'three.MP3', { type: 'audio/mpeg' }),
      new File(['d'], 'four.ogg', { type: 'audio/ogg' }),
      new File(['e'], 'notes.txt', { type: 'text/plain' }),
    ])

    expect(analytics.sends()).toEqual([
      { name: 'audio_imported', props: { count_bucket: '1-9', format: 'm4a', via: 'files' } },
      { name: 'audio_imported', props: { count_bucket: '1-9', format: 'mp3', via: 'files' } },
      { name: 'audio_imported', props: { count_bucket: '1-9', format: 'other', via: 'files' } },
    ])
  })

  it('fills the plan once when a second batch arrives while the first runs', async () => {
    await db.entitlements.put(entitlementRow())
    await db.recordings.bulkPut(oldestRecordings(3))
    const { onError, result } = setup()
    await expect.poll(() => result.current.room).toBe(2)
    const { importFiles } = result.current
    await Promise.all([
      importFiles([audio('one.m4a'), audio('two.m4a')]),
      importFiles([audio('three.m4a'), audio('four.m4a')]),
    ])
    const added = await db.recordings.filter((row) => row.source === 'upload').toArray()
    expect(added.map((row) => row.label).sort()).toEqual(['one', 'two'])
    expect(onError).toHaveBeenLastCalledWith(notAdded(2, 5))
  })

  it('reads the room before each file, so a place filled during the batch counts', async () => {
    await db.entitlements.put(entitlementRow())
    await db.recordings.bulkPut(oldestRecordings(3))
    const { importFiles, onError, result } = setup()
    await expect.poll(() => result.current.room).toBe(2)
    // In the first file's own transaction, so it always lands between the two files.
    db.recordings.hook('creating', (_key, row, transaction) => {
      if (row.label === 'one') {
        void transaction.table('recordings').put(recordingRow('pulled', { server_seq: 9 }))
      }
    })
    await importFiles([audio('one.m4a'), audio('two.m4a')])
    const added = await db.recordings.filter((row) => row.source === 'upload').toArray()
    expect(added.map((row) => row.label)).toEqual(['one'])
    expect(onError).toHaveBeenLastCalledWith(notAdded(1, 5))
  })

  it('adds the files when the recordings cannot be read', async () => {
    await db.entitlements.put(entitlementRow())
    await db.recordings.bulkPut(oldestRecordings(5))
    const { importFiles, onError, result } = setup()
    await expect.poll(() => result.current.room).toBe(0)
    const failure = new Error('read failed')
    vi.spyOn(db.recordings, 'toArray').mockRejectedValue(failure)
    await importFiles([audio('one.m4a'), audio('two.m4a')])
    expect(await db.recordings.count()).toBe(7)
    expect(onError.mock.calls).toEqual([[null]])
    expect(Sentry.captureException).toHaveBeenCalledWith(failure)
  })

  it('keeps the problems of a batch when the one after it has its own', async () => {
    await db.entitlements.put(entitlementRow())
    await db.recordings.bulkPut(oldestRecordings(3))
    const { importFiles, onError, result } = setup()
    await expect.poll(() => result.current.room).toBe(2)
    await Promise.all([
      importFiles([new File([], 'empty.m4a', { type: 'audio/mp4' })]),
      importFiles([audio('one.m4a'), audio('two.m4a'), audio('three.m4a')]),
      importFiles([audio('four.m4a'), audio('five.m4a')]),
    ])
    expect(onError).toHaveBeenLastCalledWith(`${EMPTY_FILE_ERROR} ${notAdded(3, 5)}`)

    await importFiles([audio('six.m4a')])
    expect(onError).toHaveBeenLastCalledWith(notAdded(1, 5))
  })

  it('fills the plan once when its screen is left and opened again during an import', async () => {
    await db.entitlements.put(entitlementRow())
    await db.recordings.bulkPut(oldestRecordings(3))
    const left = setup()
    await expect.poll(() => left.result.current.room).toBe(2)
    const first = left.importFiles([audio('one.m4a'), audio('two.m4a')])
    left.unmount()
    const opened = setup()
    await Promise.all([first, opened.importFiles([audio('three.m4a'), audio('four.m4a')])])
    const added = await db.recordings.filter((row) => row.source === 'upload').toArray()
    expect(added.map((row) => row.label).sort()).toEqual(['one', 'two'])
    expect(opened.onError).toHaveBeenLastCalledWith(notAdded(2, 5))
  })

  it('shows a screen opened during an import the problems met before it', async () => {
    const left = setup()
    const first = left.importFiles([new File([], 'empty.m4a', { type: 'audio/mp4' })])
    left.unmount()
    const opened = setup()
    await Promise.all([first, opened.importFiles([audio('one.m4a')])])
    expect(opened.onError).toHaveBeenLastCalledWith(EMPTY_FILE_ERROR)
  })

  it("replaces another action's error with the running import's problems, or none", async () => {
    const { importFiles, onError } = setup()
    const first = importFiles([new File([], 'empty.m4a', { type: 'audio/mp4' })])
    onError.mockClear()
    const second = importFiles([audio('one.m4a')])
    expect(onError.mock.calls).toEqual([[null]])

    await first
    onError.mockClear()
    const third = importFiles([audio('two.m4a')])
    expect(onError.mock.calls).toEqual([[EMPTY_FILE_ERROR]])
    await Promise.all([second, third])
  })

  it('sends nothing when every file is refused', async () => {
    const { importFiles, onError, analytics } = setup()
    await importFiles([new File(['notes'], 'notes.txt', { type: 'text/plain' })])

    expect(onError).toHaveBeenLastCalledWith(NOT_AUDIO_ERROR)
    expect(analytics.sends()).toEqual([])
  })
})
