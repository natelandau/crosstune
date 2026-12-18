import Dexie from 'dexie'
import { describe, expect, it, onTestFinished } from 'vitest'
import { addScans } from '../commands/scans'
import { addUploadedFile, setFileState } from '../commands/recordings'
import { createTune } from '../commands/tunes'
import { recordingFile, recordingRow } from '../test/rows'
import { addLocalOnlyRows } from './meta'
import { enqueue } from './outbox'
import { databaseName, openDatabase, type CrosstuneDb } from './schema'
import { listAudioOnDevice, listWorkServerLacks } from './unsentWork'

function freshUser() {
  const userId = `user_${crypto.randomUUID()}`
  onTestFinished(() => Dexie.delete(databaseName(userId)))
  return { userId, db: openDatabase(userId) }
}

const audio = () => new File(['abc'], 'jam.m4a', { type: 'audio/mp4' })
const NO_TUNE = { tuneId: null, label: null, durationMs: null }

async function addUnuploadedRecording(db: CrosstuneDb) {
  const id = await addUploadedFile(db, audio(), NO_TUNE)
  await setFileState(db, id, 'blocked_quota')
  await db.outbox.clear()
}

const UNSENT_WORK: [string, (db: CrosstuneDb) => Promise<void>][] = [
  ['an unuploaded recording', addUnuploadedRecording],
  [
    'a pending scan',
    async (db) => {
      const { tuneId } = await createTune(
        db,
        { composer_names: [], title: 'X' },
        { learned_from_names: [], status: 'known' },
      )
      await addScans(db, tuneId, [{ blob: new Blob(['jpeg']), width: 10, height: 20 }])
      await db.outbox.clear()
    },
  ],
  [
    'a premium hold',
    async (db) => {
      await db.recordings.put(recordingRow('rec-1', { server_seq: 0 }))
      await enqueue(db, {
        table: 'recordings',
        row_id: 'rec-1',
        op: 'upsert',
        updated_at: '2026-01-01T00:00:00.000Z',
        data: {},
      })
      await addLocalOnlyRows(db, ['rec-1'])
    },
  ],
  [
    'a pending scan held for the plan',
    async (db) => {
      const { tuneId } = await createTune(
        db,
        { composer_names: [], title: 'X' },
        { learned_from_names: [], status: 'known' },
      )
      const [scanId] = await addScans(db, tuneId, [
        { blob: new Blob(['jpeg']), width: 10, height: 20 },
      ])
      // Its queued upsert stays, as a held row's does.
      await addLocalOnlyRows(db, [scanId!])
    },
  ],
]

describe('listWorkServerLacks', () => {
  it.each(UNSENT_WORK)('lists %s', async (_case, queue) => {
    const { db } = freshUser()
    await queue(db)
    expect(await listWorkServerLacks(db)).toHaveLength(1)
  })

  it('leaves out what the server holds', async () => {
    const { db } = freshUser()
    const id = await addUploadedFile(db, audio(), NO_TUNE)
    await setFileState(db, id, 'uploaded')
    expect(await listWorkServerLacks(db)).toEqual([])
  })
})

describe('listAudioOnDevice', () => {
  it('lists a downloaded recording and not one whose audio never arrived', async () => {
    const { db } = freshUser()
    await db.recordings.bulkPut([recordingRow('has-audio'), recordingRow('no-audio')])
    await db.recording_files.bulkPut([
      recordingFile('has-audio', { blob: new Blob(['a']), local_state: 'downloaded' }),
      recordingFile('no-audio', { blob: null, local_state: 'downloading' }),
    ])
    const items = await listAudioOnDevice(db)
    expect(items.map(({ kind, id }) => ({ kind, id }))).toEqual([
      { kind: 'recording', id: 'has-audio' },
    ])
  })
})
