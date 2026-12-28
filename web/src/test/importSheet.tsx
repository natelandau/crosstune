import { page } from 'vitest/browser'
import { expect, vi } from 'vitest'
import type { CrosstuneDb } from '../db/schema'
import { DISCARD } from '../features/capture/recordCopy'
import { ImportSheet } from '../features/import/ImportSheet'
import {
  DISCARD_IMPORT_TITLE,
  editTuneName,
  PASTE,
  PASTE_LABEL,
  REVIEW,
} from '../features/import/importCopy'
import { TITLE_FIELD } from '../features/tune/tuneFormCopy'
import type { SyncEngine } from '../sync/types'
import { CONTINUE, DONE } from '../ui/confirmCopy'
import type { AnalyticsClient } from '../usage/client'
import { openTestDb } from './db'
import { dataProviders, fakeEngine } from './providers'
import { renderWithProviders, type AxesOptions } from './render'

/** Finds the parts of an open import and works through its first pages. */
export const importSheet = {
  dialog: () => page.getByRole('dialog'),
  pageNamed: (name: string) => page.getByRole('dialog', { name, exact: true }),
  button: (name: string) => importSheet.dialog().getByRole('button', { name, exact: true }),
  pasteField: () => importSheet.dialog().getByRole('textbox', { name: PASTE_LABEL }),
  openPaste: () =>
    importSheet
      .dialog()
      .getByRole('button', { name: new RegExp(`^${PASTE} `) })
      .click(),
  async paste(text: string) {
    await importSheet.openPaste()
    await importSheet.pasteField().fill(text)
    await importSheet.button(CONTINUE).click()
  },
  /** Drops a file on the scrim, as a drag from the desktop that misses the sheet does. */
  async drop(file: File) {
    await expect.element(importSheet.dialog()).toBeVisible()
    const dataTransfer = new DataTransfer()
    dataTransfer.items.add(file)
    document
      .querySelector('[data-sheet-scrim]')!
      .dispatchEvent(new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer }))
  },
  /** Changes a title on the review, so the import asks before it replaces the review. */
  async retitle(from: string, to: string) {
    await expect.element(importSheet.pageNamed(REVIEW)).toBeVisible()
    await importSheet.button(editTuneName(from)).click()
    await importSheet.dialog().getByRole('textbox', { name: TITLE_FIELD, exact: true }).fill(to)
    await importSheet.button(DONE).click()
  },
  async discardReview() {
    await page
      .getByRole('alertdialog', { name: DISCARD_IMPORT_TITLE })
      .getByRole('button', { name: DISCARD })
      .click()
  },
}

/** Opens an import. */
export function mountImport({
  db = openTestDb(),
  engine,
  axes,
  analytics,
}: {
  db?: CrosstuneDb
  engine?: Partial<SyncEngine>
  axes?: AxesOptions
  analytics?: AnalyticsClient
} = {}) {
  const onClosed = vi.fn()
  const Data = dataProviders({ db, engine: fakeEngine(engine), analytics })
  const { unmount } = renderWithProviders(
    <Data>
      <ImportSheet open entry="settings" onClosed={onClosed} />
    </Data>,
    axes,
  )
  return { db, onClosed, unmount }
}

export async function storedTitles(db: CrosstuneDb): Promise<string[]> {
  return (await db.tunes.toArray()).map(({ title }) => title).toSorted()
}
