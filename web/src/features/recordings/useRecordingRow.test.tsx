import { renderHook } from '@testing-library/react'
import type { ReactNode } from 'react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { PlayingRecordingsProvider } from '../../billing/PlayingRecordingsProvider'
import { usePlanOrUnknown } from '../../billing/usePlan'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import { addLocalOnlyRows } from '../../db/meta'
import { enqueue } from '../../db/outbox'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { fakeEngine } from '../../test/fakeSync'
import { dataProviders, fakePlayer } from '../../test/providers'
import { entitlementRow, oldestRecordings, recordingFile, recordingRow } from '../../test/rows'
import { RecordingPageOpenerContext } from '../player/recordingPageOpener'
import { PlayerContext } from '../player/usePlayer'
import { WAITS_FOR_ROOM } from './recordingCopy'
import { useLocalOnlyRows, useRecordingRow } from './useRecordingRow'
import type { RecordingView } from './useRecordings'

const premiumOpen = vi.hoisted(() => vi.fn())

vi.mock('../plan/PremiumSheetProvider', () => ({
  usePremiumSheet: () => ({ open: premiumOpen, checkout: async () => {} }),
}))

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
})

function wrapperFor(player: ReturnType<typeof fakePlayer>) {
  const Data = dataProviders({ db })
  return ({ children }: { children: ReactNode }) => (
    <Data>
      <PlayingRecordingsProvider>
        <PlayerContext.Provider value={player}>{children}</PlayerContext.Provider>
      </PlayingRecordingsProvider>
    </Data>
  )
}

function renderRow(
  recording = recordingRow('r1', { server_seq: 0, state: 'pending_upload' }),
  player = fakePlayer(),
  file?: RecordingView['file'],
) {
  const view: RecordingView = {
    recording,
    file,
    tuneId: null,
    tuneTitle: null,
    tuneKey: null,
    holdsSplitAudio: false,
  }
  return renderHook(() => useRecordingRow(view, { localOnlyRows: useLocalOnlyRows() }), {
    wrapper: wrapperFor(player),
  })
}

describe('useRecordingRow local-only line', () => {
  it('says a local-only recording waits on this device only while the plan is free', async () => {
    await db.entitlements.put(entitlementRow())
    await enqueue(db, {
      table: 'recordings',
      row_id: 'r1',
      op: 'upsert',
      updated_at: '2026-09-11T10:00:00.000Z',
      data: {},
    })
    await addLocalOnlyRows(db, ['r1'])
    const { result } = renderRow()
    await expect.poll(() => result.current.meta).toContain(WAITS_FOR_ROOM)

    // The recording is still queued until the next push, but a Premium plan sends it out.
    await db.entitlements.put(entitlementRow({ premium_source: 'comp' }))
    await expect.poll(() => result.current.meta).not.toContain(WAITS_FOR_ROOM)
  })
})

describe('useRecordingRow on a free plan', () => {
  const heldFile = recordingFile('r1', { local_state: 'uploaded', blob: new Blob(['audio']) })

  async function seedSixth() {
    await db.recordings.bulkPut([...oldestRecordings(), recordingRow('r1')])
    await db.entitlements.put(entitlementRow())
  }

  it('dims a recording held on this device and answers its play slot without playing', async () => {
    await seedSixth()
    const player = fakePlayer()
    const { result } = renderRow(recordingRow('r1'), player, heldFile)
    await expect.poll(() => result.current.disabled).toBe(true)
    expect(result.current.control).toBe('play')
    expect(result.current.offlineDownload).toBe(false)
    result.current.slot?.()
    expect(player.play).not.toHaveBeenCalled()
  })

  it('keeps the close control of a loaded recording that has lost its place', async () => {
    await seedSixth()
    const player = fakePlayer({ item: { kind: 'recording', id: 'r1' } })
    const { result } = renderHook(
      () => ({
        row: useRecordingRow({
          recording: recordingRow('r1'),
          file: heldFile,
          tuneId: null,
          tuneTitle: null,
          tuneKey: null,
          holdsSplitAudio: false,
        }),
        playing: usePlayingRecordings(),
      }),
      { wrapper: wrapperFor(player) },
    )
    await expect.poll(() => result.current.playing.plays('r1')).toBe(false)
    expect(result.current.row).toMatchObject({ control: 'close', disabled: false })
  })

  it('offers a server-held recording that is not on this device a download that fetches it', async () => {
    await seedSixth()
    const download = vi.fn(async () => null)
    const view: RecordingView = {
      recording: recordingRow('r1', { state: 'ready' }),
      file: undefined,
      tuneId: null,
      tuneTitle: null,
      tuneKey: null,
      holdsSplitAudio: false,
    }
    const Data = dataProviders({ db, engine: { ...fakeEngine(), download } })
    const { result } = renderHook(() => useRecordingRow(view), {
      wrapper: ({ children }: { children: ReactNode }) => (
        <Data>
          <PlayingRecordingsProvider>
            <PlayerContext.Provider value={fakePlayer()}>{children}</PlayerContext.Provider>
          </PlayingRecordingsProvider>
        </Data>
      ),
    })
    await expect.poll(() => result.current.control).toBe('download')
    expect(result.current.disabled).toBe(false)
    result.current.slot?.()
    await expect.poll(() => download.mock.calls).toEqual([['r1']])
  })

  it('leaves a recording undimmed on a Premium plan', async () => {
    await db.entitlements.put(entitlementRow({ premium_source: 'comp' }))
    const { result } = renderRow(recordingRow('r1', { state: 'ready' }))
    await expect.poll(() => result.current.control).toBe('download')
    expect(result.current.disabled).toBe(false)
  })

  it.each([
    ['accepted', 3],
    ['refused', 0],
  ])(
    'offers a retry, and no wait for room, for a failed upload of a recording the server %s',
    async (_name, serverSeq) => {
      await db.entitlements.put(entitlementRow())
      const view: RecordingView = {
        recording: recordingRow('r1', { server_seq: serverSeq, state: 'pending_upload' }),
        file: recordingFile('r1', { local_state: 'failed_upload', blob: new Blob(['audio']) }),
        tuneId: null,
        tuneTitle: null,
        tuneKey: null,
        holdsSplitAudio: false,
      }
      const { result } = renderHook(
        () => ({
          row: useRecordingRow(view, { localOnlyRows: useLocalOnlyRows() }),
          plan: usePlanOrUnknown().kind,
        }),
        { wrapper: wrapperFor(fakePlayer()) },
      )
      await expect.poll(() => result.current.plan).toBe('free')
      expect(result.current.row.retry).toBe('upload')
      expect(result.current.row.meta).not.toContain(WAITS_FOR_ROOM)
    },
  )

  it('leaves a recording with nothing to play yet undimmed, without a slot control', async () => {
    await db.entitlements.put(entitlementRow())
    const view: RecordingView = {
      recording: recordingRow('r1', { state: 'failed' }),
      file: undefined,
      tuneId: null,
      tuneTitle: null,
      tuneKey: null,
      holdsSplitAudio: false,
    }
    const { result } = renderHook(
      () => ({ row: useRecordingRow(view), plan: usePlanOrUnknown().kind }),
      { wrapper: wrapperFor(fakePlayer()) },
    )
    await expect.poll(() => result.current.plan).toBe('free')
    expect(result.current.row.control).toBe('none')
    expect(result.current.row.disabled).toBe(false)
    expect(result.current.row.slot).toBeUndefined()
  })

  it('opens the page of a failed recording instead of the Plan sheet with five others held', async () => {
    await db.recordings.bulkPut([...oldestRecordings(), recordingRow('r1', { state: 'failed' })])
    await db.entitlements.put(entitlementRow())
    const openPage = vi.fn()
    const Providers = wrapperFor(fakePlayer())
    const { result } = renderHook(
      () => ({
        row: useRecordingRow({
          recording: recordingRow('r1', { state: 'failed' }),
          file: undefined,
          tuneId: null,
          tuneTitle: null,
          tuneKey: null,
          holdsSplitAudio: false,
        }),
        limit: usePlayingRecordings().limit,
      }),
      {
        wrapper: ({ children }: { children: ReactNode }) => (
          <Providers>
            <RecordingPageOpenerContext.Provider value={openPage}>
              {children}
            </RecordingPageOpenerContext.Provider>
          </Providers>
        ),
      },
    )
    await expect.poll(() => result.current.limit).toBe(5)
    result.current.row.open()
    expect(openPage).toHaveBeenCalledWith('r1', expect.anything())
    expect(premiumOpen).not.toHaveBeenCalled()
  })
})
