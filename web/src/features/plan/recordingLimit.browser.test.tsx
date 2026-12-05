import { expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { deleteRecording } from '../../commands/recordings'
import { setStorage } from '../../db/meta'
import type { CrosstuneDb } from '../../db/schema'
import { MAX_RECORDING_MS } from '../../domain/recordingLimits'
import { destination } from '../../layout/destinations'
import { RECORD_LABEL } from '../../layout/tabs'
import type { SyncEngine } from '../../sync/types'
import { openTestDb } from '../../test/db'
import { FakeRecorder, fakeMediaForTest } from '../../test/fakeMedia'
import { planSheet } from '../../test/planSheet'
import { fakePlaybackEngine } from '../../test/providers'
import { renderApp } from '../../test/renderApp'
import { RoomProbe, roomProbe } from '../../test/RoomProbe'
import { entitlementRow, oldestRecordings, recordingFile, recordingRow } from '../../test/rows'
import { MUST_SPLIT_FREE } from '../../text/format'
import { CLOSE } from '../../ui/confirmCopy'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { NEW_RECORDING, STOP } from '../capture/recordCopy'
import { SPLIT } from '../practice/splitCopy'
import { TRIM } from '../practice/trimCopy'
import { DOWNLOAD, playName, retryName } from '../recordings/recordingNames'
import { STORAGE_USED } from '../recordings/recordingsCopy'
import {
  BUY_PREMIUM,
  freeCount,
  lastPlaceFilled,
  notAdded,
  overLimitCount,
  recordingPlace,
} from './planCopy'

const WIDE = { width: 1280, height: 800 }
const RECORDINGS = destination('recordings')

async function mount(
  db: CrosstuneDb,
  {
    path = RECORDINGS.root,
    room,
    sync,
  }: { path?: string; room: number; sync?: Partial<SyncEngine> },
) {
  await db.entitlements.put(entitlementRow())
  const analytics = recordingAnalytics()
  const playbackEngine = fakePlaybackEngine()
  await renderApp({
    path,
    db,
    frame: WIDE,
    sync,
    playbackEngine,
    wrap: (app) => (
      <AnalyticsProvider client={analytics}>
        {app}
        <RoomProbe />
      </AnalyticsProvider>
    ),
  })
  await expect.element(roomProbe()).toHaveTextContent(String(room))
  const sent = (name: string) => analytics.sends().filter((send) => send.name === name)
  return { playbackEngine, sent }
}

const recorder = () => page.getByRole('dialog', { name: NEW_RECORDING })
const row = (name: string) => page.getByRole('row', { name: new RegExp(name) })
const lastPlaceMessage = () => page.getByText(lastPlaceFilled(5))

async function startRecording() {
  await page.getByRole('button', { name: RECORD_LABEL }).click()
  await expect.element(recorder().getByRole('timer')).toBeVisible()
}

async function saveRecording(db: CrosstuneDb, held: number) {
  await recorder().getByRole('button', { name: STOP }).click()
  await expect.element(recorder()).not.toBeInTheDocument()
  await expect.poll(() => db.recordings.filter((saved) => !saved.deleted_at).count()).toBe(held)
}

it('adds the files that fit, in the order chosen, and says how many it did not add', async () => {
  const db = openTestDb()
  await db.recordings.bulkPut(oldestRecordings(2))
  const { sent } = await mount(db, { room: 3 })
  const files = Array.from(
    { length: 7 },
    (_, i) => new File(['abc'], `file-${i + 1}.m4a`, { type: 'audio/mp4' }),
  )
  await userEvent.upload(document.querySelector<HTMLInputElement>('input[type="file"]')!, files)

  await expect.element(page.getByRole('alert')).toHaveTextContent(notAdded(4, 5))
  const added = await db.recordings.filter((recording) => recording.source === 'upload').toArray()
  expect(added.map((recording) => recording.label).sort()).toEqual(['file-1', 'file-2', 'file-3'])
  await expect.element(lastPlaceMessage()).toBeVisible()
  expect(sent('recording_limit_reached')).toHaveLength(1)
  expect(sent('premium_sheet_shown')).toEqual([])
})

it('plays and exports a recording too long to upload, and never offers Split', async () => {
  const db = openTestDb()
  await db.recordings.put(recordingRow('long', { label: 'Long jam', state: 'pending_upload' }))
  await db.recording_files.put(
    recordingFile('long', {
      blob: new Blob(['x'], { type: 'audio/mp4' }),
      local_state: 'captured',
      local_duration_ms: MAX_RECORDING_MS + 3_600_000,
    }),
  )
  const { playbackEngine } = await mount(db, { room: 4 })
  await expect.element(row('Long jam')).toHaveTextContent(MUST_SPLIT_FREE)
  await row('Long jam')
    .getByRole('button', { name: playName('Long jam'), exact: true })
    .click()
  await expect.poll(() => playbackEngine.getState().playing).toBe(true)

  await row('Long jam').click()
  await page.getByRole('main').getByRole('button', { name: MORE_ACTIONS }).click()
  const item = (name: string) => page.getByRole('menuitem', { name, exact: true })
  await expect.element(item(TRIM)).toBeVisible()
  await expect.element(item(DOWNLOAD)).not.toHaveAttribute('aria-disabled', 'true')
  expect(item(SPLIT).query()).toBeNull()
})

it('keeps recording and saves when another device fills the last place meanwhile', async () => {
  fakeMediaForTest()
  const db = openTestDb()
  await db.recordings.bulkPut(oldestRecordings(4))
  const { sent } = await mount(db, { room: 1 })
  await startRecording()
  await db.recordings.bulkPut(oldestRecordings())
  await expect.element(roomProbe()).toHaveTextContent('0')

  await expect.element(recorder().getByRole('timer')).toBeVisible()
  expect(FakeRecorder.instances[0]?.state).toBe('recording')
  await expect.element(recorder().getByText(recordingPlace(5, 5))).not.toBeInTheDocument()
  expect(planSheet().query()).toBeNull()
  await saveRecording(db, 6)
  // The other device's recording took the last place, so this save reports nothing.
  await expect.element(page.getByText(overLimitCount(5, 6))).toBeVisible()

  // Two deletes leave one place, whose own report follows any the save before it made.
  await deleteRecording(db, 'oldest-1')
  await deleteRecording(db, 'oldest-2')
  await expect.element(roomProbe()).toHaveTextContent('1')
  await startRecording()
  await expect.element(lastPlaceMessage()).not.toBeInTheDocument()
  await saveRecording(db, 5)
  await expect.element(lastPlaceMessage()).toBeVisible()
  expect(sent('recording_limit_reached')).toHaveLength(1)
})

it('says that a saved recording took the last place, once for each time it is filled', async () => {
  fakeMediaForTest()
  const db = openTestDb()
  await db.recordings.bulkPut(oldestRecordings(3))
  const { sent } = await mount(db, { room: 2 })
  await startRecording()
  await expect.element(recorder().getByText(recordingPlace(4, 5))).toBeVisible()
  await saveRecording(db, 4)
  await expect.element(page.getByText(freeCount(4, 5))).toBeVisible()

  await startRecording()
  await expect.element(lastPlaceMessage()).not.toBeInTheDocument()
  await saveRecording(db, 5)
  await expect.element(lastPlaceMessage()).toBeVisible()
  // One, so the save that left a place reported nothing.
  expect(sent('recording_limit_reached')).toHaveLength(1)

  await page.getByRole('button', { name: BUY_PREMIUM }).click()
  await expect.element(planSheet()).toBeVisible()
  expect(sent('premium_sheet_shown')).toEqual([
    {
      name: 'premium_sheet_shown',
      props: { reason: 'recordings', from: 'recording_saved', presentation: 'sheet' },
    },
  ])
  await planSheet().getByRole('button', { name: CLOSE }).click()
  await expect.element(planSheet()).not.toBeInTheDocument()

  await deleteRecording(db, 'oldest-1')
  await expect.element(roomProbe()).toHaveTextContent('1')
  await startRecording()
  await expect.element(lastPlaceMessage()).not.toBeInTheDocument()
  await saveRecording(db, 5)
  await expect.element(lastPlaceMessage()).toBeVisible()
  await expect.poll(() => sent('recording_limit_reached')).toHaveLength(2)
})

it.each([
  { held: 0, room: 5, count: freeCount(0, 5) },
  { held: 2, room: 3, count: freeCount(2, 5) },
  { held: 7, room: 0, count: overLimitCount(5, 7) },
])('counts $held recordings on the Recordings screen of a free plan', async (example) => {
  const db = openTestDb()
  await db.recordings.bulkPut(oldestRecordings(example.held))
  await mount(db, { room: example.room })
  await expect.element(page.getByText(example.count, { exact: true })).toBeVisible()
})

it("meters a free plan's storage under its recordings", async () => {
  const db = openTestDb()
  await setStorage(db, { used_bytes: 12_000_000, quota_bytes: 1, max_file_bytes: 1 })
  await db.recordings.bulkPut(oldestRecordings(2))
  await mount(db, { room: 3 })
  await expect
    .element(page.getByRole('progressbar', { name: STORAGE_USED }))
    .toHaveAttribute('aria-valuenow', '12')
})

it.each([
  { held: 5, room: 0, retries: false },
  { held: 4, room: 1, retries: true },
])(
  'retries a failed recording with no audio only with a place left ($room left)',
  async ({ held, room, retries }) => {
    const db = openTestDb()
    await db.recordings.bulkPut([
      ...oldestRecordings(held),
      recordingRow('failed', { label: 'Broken import', state: 'failed', server_seq: 9 }),
    ])
    const retry = vi.fn(async () => {})
    const { sent } = await mount(db, { room, sync: { retry } })
    await row('Broken import')
      .getByRole('button', { name: retryName('transcode', 'Broken import') })
      .click()

    if (retries) {
      await expect.poll(() => retry.mock.calls).toEqual([['failed']])
      expect(sent('premium_sheet_shown')).toEqual([])
    } else {
      await expect.element(planSheet()).toBeVisible()
      expect(retry).not.toHaveBeenCalled()
    }
  },
)

it('retries a failed recording that still has audio at the limit', async () => {
  const db = openTestDb()
  await db.recordings.bulkPut([
    ...oldestRecordings(4),
    recordingRow('failed', { label: 'Bad cut', state: 'failed', playback_bytes: 1, server_seq: 9 }),
  ])
  const retry = vi.fn(async () => {})
  await mount(db, { room: 0, sync: { retry } })
  await row('Bad cut')
    .getByRole('button', { name: retryName('transcode', 'Bad cut') })
    .click()
  await expect.poll(() => retry.mock.calls).toEqual([['failed']])
})
