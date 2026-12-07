import Dexie from 'dexie'
import { unzipSync } from 'fflate'
import { page } from 'vitest/browser'
import { describe, expect, it, onTestFinished, vi } from 'vitest'
import { accountDeletedHere, markAccountDeletedHere } from '../../auth/session'
import { interruptedCapture } from '../../test/interruptedCapture'
import { readAccountDeletedAt, saveAccountDeletedAt } from '../../db/meta'
import { databaseName, openDatabase } from '../../db/schema'
import { recordingFile, recordingRow, tuneRow } from '../../test/rows'
import { renderWithProviders } from '../../test/render'
import { CLOSE, DELETE } from '../../ui/confirmCopy'
import { AccountDeletedScreen } from './AccountDeletedScreen'
import {
  ACCOUNT_DELETED_BODY_EMPTY,
  ACCOUNT_DELETED_BODY_WITH_LIST,
  ACCOUNT_DELETED_TITLE,
  DELETE_EVERYTHING_CONFIRM_BODY,
  DELETE_EVERYTHING_CONFIRM_TITLE,
  DELETE_EVERYTHING_FROM_DEVICE,
  DELETE_FROM_BROWSER,
  DELETE_KEPT_CONFIRM_TITLE,
  exportItemsLabel,
} from './keptDataCopy'

const audio = () => new Blob([new Uint8Array([1, 2, 3])], { type: 'audio/mp4' })

/** A deleted account's database, closed, holding one recording whose audio is here and one
 * whose audio is only on the server. */
async function deletedAccount({
  withAudio = true,
  marked = true,
}: { withAudio?: boolean; marked?: boolean } = {}) {
  const userId = `user_${crypto.randomUUID()}`
  onTestFinished(() => Dexie.delete(databaseName(userId)))
  const db = openDatabase(userId)
  if (marked) await saveAccountDeletedAt(db, new Date('2026-12-01T00:00:00Z'))
  await db.tunes.put(tuneRow('t1', 'Reel Practice'))
  await db.recordings.bulkPut([
    recordingRow('r-here', { tune_id: 't1', duration_ms: 134_000 }),
    recordingRow('r-away', {
      tune_id: 't1',
      label: 'Only on the server',
      playback_mime: 'audio/mp4',
    }),
  ])
  if (withAudio) {
    await db.recording_files.put(
      recordingFile('r-here', { blob: audio(), local_state: 'uploaded' }),
    )
  }
  db.close()
  return userId
}

describe('AccountDeletedScreen', () => {
  it('lists the recordings whose audio is here, with Export and Delete', async () => {
    const userId = await deletedAccount()
    renderWithProviders(
      <AccountDeletedScreen userId={userId} showTitles onDeleted={() => {}} onClose={() => {}} />,
    )
    await expect.element(page.getByRole('heading', { name: ACCOUNT_DELETED_TITLE })).toBeVisible()
    await expect.element(page.getByText(ACCOUNT_DELETED_BODY_WITH_LIST)).toBeVisible()
    await expect.element(page.getByText('Reel Practice')).toBeVisible()
    expect(page.getByText('Only on the server').query()).toBeNull()
    await expect.element(page.getByRole('button', { name: exportItemsLabel(1) })).toBeVisible()
    await expect
      .element(page.getByRole('button', { name: DELETE_EVERYTHING_FROM_DEVICE }))
      .toBeVisible()
  })

  it('with nothing on the device, offers only Delete', async () => {
    const userId = await deletedAccount({ withAudio: false })
    renderWithProviders(
      <AccountDeletedScreen userId={userId} showTitles onDeleted={() => {}} onClose={() => {}} />,
    )
    await expect.element(page.getByText(ACCOUNT_DELETED_BODY_EMPTY, { exact: true })).toBeVisible()
    await expect
      .element(page.getByRole('button', { name: DELETE_EVERYTHING_FROM_DEVICE }))
      .toBeVisible()
    expect(page.getByRole('button', { name: /^Export/ }).query()).toBeNull()
  })

  it('opened outside the browser session that found the deletion, shows no titles and no Export', async () => {
    const userId = await deletedAccount()
    renderWithProviders(
      <AccountDeletedScreen
        userId={userId}
        showTitles={false}
        onDeleted={() => {}}
        onClose={() => {}}
      />,
    )
    await expect.element(page.getByRole('button', { name: DELETE_FROM_BROWSER })).toBeVisible()
    expect(page.getByText('Reel Practice').query()).toBeNull()
    expect(page.getByRole('button', { name: /^Export/ }).query()).toBeNull()
  })

  it('exports the files on this device without calling the network', async () => {
    const userId = await deletedAccount()
    const network = vi.spyOn(globalThis, 'fetch')
    const download = vi.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(() => {})
    renderWithProviders(
      <AccountDeletedScreen userId={userId} showTitles onDeleted={() => {}} onClose={() => {}} />,
    )
    await page.getByRole('button', { name: exportItemsLabel(1) }).click()
    await expect.poll(() => download.mock.calls.length).toBe(1)
    expect(network).not.toHaveBeenCalled()
    expect(await Dexie.exists(databaseName(userId))).toBe(true)
  })

  it('finishes an interrupted capture, then lists and exports it without calling the network', async () => {
    const userId = await deletedAccount()
    const chunk = await interruptedCapture(userId)
    const network = vi.spyOn(globalThis, 'fetch')
    const zipped: Blob[] = []
    const objectUrl = URL.createObjectURL.bind(URL)
    vi.spyOn(URL, 'createObjectURL').mockImplementation((blob) => {
      if (blob instanceof Blob) zipped.push(blob)
      return objectUrl(blob)
    })
    vi.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(() => {})
    renderWithProviders(
      <AccountDeletedScreen userId={userId} showTitles onDeleted={() => {}} onClose={() => {}} />,
    )
    await expect.poll(() => page.getByRole('listitem').all().length).toBe(2)
    await page.getByRole('button', { name: exportItemsLabel(2) }).click()
    await expect.poll(() => zipped.length).toBe(1)
    const files = Object.values(unzipSync(new Uint8Array(await zipped[0]!.arrayBuffer())))
    expect(files).toContainEqual(chunk)
    expect(network).not.toHaveBeenCalled()
  })

  it('stores a missing deleted mark before it offers Close', async () => {
    const userId = await deletedAccount({ marked: false })
    renderWithProviders(
      <AccountDeletedScreen userId={userId} showTitles onDeleted={() => {}} onClose={() => {}} />,
    )
    await expect.element(page.getByRole('button', { name: CLOSE })).toBeVisible()
    const db = openDatabase(userId)
    onTestFinished(() => db.close())
    expect(await readAccountDeletedAt(db)).not.toBeNull()
  })

  it('offers only Delete while the deleted mark cannot be stored', async () => {
    const userId = await deletedAccount({ marked: false })
    const probe = openDatabase(userId)
    // Each database's tables derive from the one Table prototype that holds put.
    const tableMethods = Object.getPrototypeOf(
      Object.getPrototypeOf(probe.meta),
    ) as typeof probe.meta
    probe.close()
    const put = tableMethods.put
    vi.spyOn(tableMethods, 'put').mockImplementation(function (this: typeof probe.meta, ...args) {
      if (this.name === 'meta') return Dexie.Promise.reject(new Dexie.AbortError('write refused'))
      return put.apply(this, args)
    })
    renderWithProviders(
      <AccountDeletedScreen userId={userId} showTitles onDeleted={() => {}} onClose={() => {}} />,
    )
    await expect
      .element(page.getByRole('button', { name: DELETE_EVERYTHING_FROM_DEVICE }))
      .toBeVisible()
    expect(page.getByRole('button', { name: CLOSE }).query()).toBeNull()
  })

  it.each([
    [
      'with titles',
      true,
      DELETE_EVERYTHING_FROM_DEVICE,
      DELETE_EVERYTHING_CONFIRM_TITLE,
      DELETE_EVERYTHING_CONFIRM_BODY,
    ],
    [
      'without titles',
      false,
      DELETE_FROM_BROWSER,
      DELETE_KEPT_CONFIRM_TITLE,
      DELETE_EVERYTHING_CONFIRM_BODY,
    ],
  ])('%s, asks its own question before Delete', async (_, showTitles, label, title, body) => {
    const userId = await deletedAccount()
    renderWithProviders(
      <AccountDeletedScreen
        userId={userId}
        showTitles={showTitles}
        onDeleted={() => {}}
        onClose={() => {}}
      />,
    )
    await page.getByRole('button', { name: label }).click()
    const dialog = page.getByRole('alertdialog', { name: title })
    await expect.element(dialog).toBeVisible()
    await expect.element(dialog).toHaveAccessibleDescription(body)
  })

  it('deletes the database on Delete, then reports it gone', async () => {
    const userId = await deletedAccount()
    markAccountDeletedHere(userId)
    const onDeleted = vi.fn()
    renderWithProviders(
      <AccountDeletedScreen userId={userId} showTitles onDeleted={onDeleted} onClose={() => {}} />,
    )
    await page.getByRole('button', { name: DELETE_EVERYTHING_FROM_DEVICE }).click()
    await page.getByRole('button', { name: DELETE, exact: true }).click()
    await expect.poll(() => onDeleted.mock.calls.length).toBe(1)
    expect(await Dexie.exists(databaseName(userId))).toBe(false)
    expect(accountDeletedHere()).toBeNull()
  })
})
