import { devices, expect, test, type Page } from '@playwright/test'
import { unzipSync } from 'fflate'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { NEW_RECORDING, STOP } from '../src/features/capture/recordCopy'
import { PLAYER_REGION } from '../src/features/player/playerCopy'
import { PAUSE } from '../src/features/player/transportCopy'
import {
  CHOOSE_SCAN_FILES,
  openScanName,
  scanName,
  scanViewerName,
} from '../src/features/scans/scanCopy'
import {
  EXPORT_ACTION,
  EXPORT_COMPLETE_NOTE,
  EXPORT_DATA,
  EXPORT_TITLE,
} from '../src/features/settings/export/exportCopy'
import { IMPORT_AND_EXPORT } from '../src/features/settings/settingsCopy'
import { RECORD } from '../src/features/tune/tuneMediaCopy'
import { RECORDINGS_SECTION } from '../src/features/tune/tuneScreenCopy'
import { CLOSE } from '../src/ui/confirmCopy'
import {
  addTune,
  createThrowawayUser,
  DEFAULT_LABEL,
  endComp,
  expectNoOverlay,
  openSetting,
  openTab,
  playRecording,
  removeClerkUser,
  signInAs,
  tunePage,
  unique,
  syncNow,
  waitForReady,
} from './helpers'

const SCAN = fileURLToPath(new URL('./fixtures/scan.jpg', import.meta.url))

// The Stop button pulses while recording, so Playwright never sees it stable without this.
test.use({ reducedMotion: 'reduce' })

/** Open the export sheet from Settings and press Export, returning the zip's entries. */
async function exportZip(page: Page): Promise<Record<string, Uint8Array>> {
  await openSetting(page, IMPORT_AND_EXPORT)
  await page.getByRole('button', { name: EXPORT_DATA }).click()
  const sheet = page.getByRole('dialog', { name: EXPORT_TITLE })
  await expect(sheet.getByText(EXPORT_COMPLETE_NOTE)).toBeVisible()
  const download = page.waitForEvent('download')
  await sheet.getByRole('button', { name: EXPORT_ACTION, exact: true }).click()
  const path = await (await download).path()
  return unzipSync(new Uint8Array(readFileSync(path)))
}

interface DeviceFiles {
  recordings: number
  audioOnDevice: number
  scans: number
}

/** The rows of each of `stores` in the signed-in user's local database, read from IndexedDB. */
function readStores(page: Page, stores: string[]): Promise<Record<string, unknown[]>> {
  return page.evaluate(async (names) => {
    const [info] = (await indexedDB.databases()).filter((db) => db.name?.startsWith('crosstune-'))
    const db = await new Promise<IDBDatabase>((resolve, reject) => {
      const open = indexedDB.open(info!.name!)
      open.onsuccess = () => resolve(open.result)
      open.onerror = () => reject(open.error)
    })
    const all = (store: string) =>
      new Promise<unknown[]>((resolve, reject) => {
        const request = db.transaction(store).objectStore(store).getAll()
        request.onsuccess = () => resolve(request.result)
        request.onerror = () => reject(request.error)
      })
    const rows = await Promise.all(names.map(all))
    db.close()
    return Object.fromEntries(names.map((name, index) => [name, rows[index]!]))
  }, stores)
}

/** What the signed-in user's local database holds. */
async function deviceFiles(page: Page): Promise<DeviceFiles> {
  const stores = await readStores(page, ['recordings', 'recording_files', 'scans'])
  const recordings = stores.recordings as { deleted_at: string | null }[]
  const files = stores.recording_files as { blob: Blob | null }[]
  const scans = stores.scans as { deleted_at: string | null }[]
  return {
    recordings: recordings.filter((row) => !row.deleted_at).length,
    audioOnDevice: files.filter((file) => file.blob).length,
    scans: scans.filter((row) => !row.deleted_at).length,
  }
}

/** The server state of each live recording, as the device last pulled it. */
async function recordingStates(page: Page): Promise<string[]> {
  const { recordings } = await readStores(page, ['recordings'])
  return (recordings as { state: string; deleted_at: string | null }[])
    .filter((row) => !row.deleted_at)
    .map((row) => row.state)
}

test('exports the library as a zip download', async ({ page }) => {
  const { id, emailAddress } = await createThrowawayUser()
  try {
    await signInAs(page, emailAddress, { newAccount: true })
    await addTune(page, unique("Cooley's"), 'D')

    await openSetting(page, IMPORT_AND_EXPORT)
    await page.getByRole('button', { name: EXPORT_DATA }).click()
    const download = page.waitForEvent('download')
    await page
      .getByRole('dialog', { name: EXPORT_TITLE })
      .getByRole('button', { name: EXPORT_ACTION, exact: true })
      .click()

    expect((await download).suggestedFilename()).toMatch(
      /^crosstune-export-\d{4}-\d{2}-\d{2}\.zip$/,
    )
  } finally {
    await removeClerkUser(id)
  }
})

test('an account whose Premium has ended exports, opens, and plays what it holds', async ({
  page,
  browser,
}) => {
  test.setTimeout(240_000)
  const { id, emailAddress } = await createThrowawayUser()
  try {
    await signInAs(page, emailAddress, { newAccount: true })
    const first = unique('Sally Goodin')
    await addTune(page, first, 'A')
    const firstUrl = page.url()
    await page.getByLabel(CHOOSE_SCAN_FILES).setInputFiles(SCAN)
    await expect(tunePage(page).getByRole('button', { name: openScanName(0) })).toBeVisible()

    await openTab(page, 'catalog')
    await addTune(page, unique('Forked Deer'), 'D')
    await page.getByLabel(CHOOSE_SCAN_FILES).setInputFiles(SCAN)
    await expect(tunePage(page).getByRole('button', { name: openScanName(0) })).toBeVisible()

    await page.goto(firstUrl)
    await tunePage(page).getByRole('button', { name: RECORD, exact: true }).click()
    const recorder = page.getByRole('dialog', { name: NEW_RECORDING })
    await expect(recorder.getByRole('timer')).toHaveText(/^0:0[3-9]$/, { timeout: 15_000 })
    await recorder.getByRole('button', { name: STOP, exact: true }).click()

    const row = tunePage(page)
      .getByRole('grid', { name: RECORDINGS_SECTION })
      .getByRole('row')
      .first()
    await expect(row).toContainText(DEFAULT_LABEL)
    // Scans upload ahead of recordings in each transfer pass, so a ready recording means
    // both scans are stored too.
    await waitForReady(page, row, {
      timeout: 120_000,
      restore: async () => {
        await page.goto(firstUrl)
        await expect(row).toBeVisible()
      },
    })

    // A row with no busy label can still be mid-transcode on the server, and a new device can
    // fetch only a ready recording.
    await expect
      .poll(
        async () => {
          const states = await recordingStates(page)
          if (states.some((state) => state !== 'ready')) await syncNow(page)
          return states
        },
        { timeout: 60_000, intervals: [3_000] },
      )
      .toEqual(['ready'])
    endComp(id)

    const freshDevice = await browser.newContext({ ...devices['Pixel 7'] })
    try {
      const page2 = await freshDevice.newPage()
      await signInAs(page2, emailAddress)
      await page2.goto(firstUrl)
      const recordingRow = tunePage(page2)
        .getByRole('grid', { name: RECORDINGS_SECTION })
        .getByRole('row')
        .first()
      await expect(recordingRow).toContainText(DEFAULT_LABEL)
      // Every row has arrived and the audio has not, so the export can only get it by fetching.
      await expect
        .poll(() => deviceFiles(page2), { timeout: 30_000 })
        .toEqual({ recordings: 1, audioOnDevice: 0, scans: 2 })

      const files = await exportZip(page2)
      const audio = Object.keys(files).filter((path) => path.startsWith('recordings/'))
      const scans = Object.keys(files).filter((path) => path.startsWith('scans/'))
      expect(audio).toHaveLength(1)
      expect(scans).toHaveLength(2)
      for (const path of [...audio, ...scans]) expect(files[path]!.length).toBeGreaterThan(0)

      await page2.goto(firstUrl)
      await tunePage(page2)
        .getByRole('button', { name: openScanName(0) })
        .click()
      const viewer = page2.getByRole('dialog', { name: scanViewerName(first) })
      await expect(viewer.getByRole('img', { name: scanName(0) })).toBeVisible({ timeout: 30_000 })
      await viewer.getByRole('button', { name: CLOSE, exact: true }).click()
      await expectNoOverlay(page2)

      await playRecording(recordingRow)
      const player = page2.getByRole('region', { name: PLAYER_REGION })
      await expect(player.getByRole('button', { name: PAUSE })).toBeVisible()
    } finally {
      await freshDevice.close()
    }
  } finally {
    await removeClerkUser(id)
  }
})
