import { describe, expect, it, onTestFinished, vi } from 'vitest'
import type { RecordingFile, UploadHandoff } from '../db/recordings'
import { addLocalOnlyRows } from '../db/meta'
import { enqueue } from '../db/outbox'
import type { CrosstuneDb } from '../db/schema'
import type { LocalRecording } from '../db/types'
import { openTestDb } from '../test/db'
import { entitlementRow, recordingFile, recordingRow } from '../test/rows'
import { pollStill } from '../test/stillPoll'
import { pageUploadWaiting, startLeaveGuard } from './leaveGuard'

const AT = '2026-09-11T10:00:00.000Z'
const live: UploadHandoff = {
  url: 'https://fake.r2/r1/upload',
  confirm_token: 'token',
  content_type: 'audio/mp4',
  expires_at: Date.now() + 600_000,
  attempts: 0,
}

/** A recording the server accepted, on a free plan, with the file that waits for it. */
async function seed(file: Partial<RecordingFile>, row: Partial<LocalRecording> = {}) {
  const db = openTestDb()
  await db.entitlements.put(entitlementRow())
  await db.recordings.put(recordingRow('r1', { server_seq: 1, ...row }))
  await db.recording_files.put(recordingFile('r1', file))
  return db
}

function queueUpsert(db: CrosstuneDb): Promise<void> {
  return enqueue(db, {
    table: 'recordings',
    row_id: 'r1',
    op: 'upsert',
    updated_at: AT,
    data: {},
  })
}

describe('pageUploadWaiting', () => {
  it.each<[string, Partial<RecordingFile>, Partial<LocalRecording>, boolean, boolean]>([
    ['a captured file', {}, {}, true, true],
    ['an uploading file with no hand-off', { local_state: 'uploading' }, {}, true, true],
    ['a live hand-off', { local_state: 'uploading', handoff: live }, {}, true, false],
    ['a file blocked by quota', { local_state: 'blocked_quota' }, {}, true, false],
    ['a deleted recording', {}, { deleted_at: AT }, true, false],
    ['no connection', {}, {}, false, false],
    ['an uploaded file', { local_state: 'uploaded' }, {}, true, false],
  ])('%s', async (_name, file, row, online, expected) => {
    const db = await seed(file, row)
    expect(await pageUploadWaiting(db, () => online)).toBe(expected)
  })

  it.each([
    { name: 'its change queued', queued: true, held: false, expected: true },
    { name: 'its change queued and held', queued: true, held: true, expected: false },
    { name: 'nothing queued', queued: false, held: false, expected: false },
  ])('a recording the server has not accepted, with $name', async ({ queued, held, expected }) => {
    const db = await seed({}, { server_seq: 0 })
    if (queued) await queueUpsert(db)
    if (held) await addLocalOnlyRows(db, ['r1'])
    expect(await pageUploadWaiting(db, () => true)).toBe(expected)
  })
})

describe('startLeaveGuard', () => {
  async function prevented(target: Window): Promise<boolean> {
    const event = new Event('beforeunload', { cancelable: true })
    target.dispatchEvent(event)
    return event.defaultPrevented
  }

  it('asks before leaving only while an upload waits', async () => {
    const db = await seed({})
    const target = new EventTarget() as unknown as Window
    const stop = startLeaveGuard(db, { target, isOnline: () => true })
    try {
      await expect.poll(() => prevented(target)).toBe(true)
      await db.recording_files.update('r1', { local_state: 'uploaded' })
      await expect.poll(() => prevented(target)).toBe(false)
    } finally {
      stop()
    }
  })

  it('stops asking once a refusal holds the recording', async () => {
    const db = await seed({}, { server_seq: 0 })
    await queueUpsert(db)
    const target = new EventTarget() as unknown as Window
    const stop = startLeaveGuard(db, { target, isOnline: () => true })
    try {
      await expect.poll(() => prevented(target)).toBe(true)
      await addLocalOnlyRows(db, ['r1'])
      await expect.poll(() => prevented(target)).toBe(false)
    } finally {
      stop()
    }
  })

  it('stops asking once stopped', async () => {
    const db = await seed({})
    const target = new EventTarget() as unknown as Window
    const stop = startLeaveGuard(db, { target, isOnline: () => true })
    try {
      await expect.poll(() => prevented(target)).toBe(true)
    } finally {
      stop()
    }
    expect(await prevented(target)).toBe(false)
  })

  it('follows the connection without a database change', async () => {
    const db = await seed({})
    const target = new EventTarget() as unknown as Window
    let online = true
    const stop = startLeaveGuard(db, { target, isOnline: () => online })
    try {
      await expect.poll(() => prevented(target)).toBe(true)
      online = false
      target.dispatchEvent(new Event('offline'))
      await expect.poll(() => prevented(target)).toBe(false)
      online = true
      target.dispatchEvent(new Event('online'))
      await expect.poll(() => prevented(target)).toBe(true)
    } finally {
      stop()
    }
  })

  it('asks again once a live hand-off expires', async () => {
    const db = await seed({
      local_state: 'uploading',
      handoff: { ...live, expires_at: Date.now() + 60_000 },
    })
    const target = new EventTarget() as unknown as Window
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'Date'] })
    const scheduled = vi.spyOn(globalThis, 'setTimeout')
    // The spy wraps the fake setTimeout, and Vitest's next restore of every mock would put the
    // fake back after the real timers return. Restoring all mocks first drops the spy for good.
    onTestFinished(() => {
      vi.restoreAllMocks()
      vi.useRealTimers()
    })
    const stop = startLeaveGuard(db, { target, isOnline: () => true })
    try {
      // The first evaluation has applied once it scheduled the expiry wake-up.
      await pollStill(() =>
        scheduled.mock.calls.some(([, delay]) => Number(delay) > 50_000 && Number(delay) <= 60_001),
      ).toBe(true)
      expect(await prevented(target)).toBe(false)
      vi.advanceTimersByTime(60_001)
      await pollStill(() => prevented(target)).toBe(true)
    } finally {
      stop()
    }
  })
})
