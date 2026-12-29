import { expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { openTestDb } from '../../test/db'
import { importSheet } from '../../test/importSheet'
import { renderApp } from '../../test/renderApp'
import { CANCEL } from '../../ui/confirmCopy'
import { SOMETHING_WENT_WRONG } from '../../ui/useAction'
import { DISCARD_IMPORT_TITLE, IMPORT_TUNES } from './importCopy'
import { loadImportSheet } from './loadImportSheet'

vi.mock('@clerk/react', () => import('../../fixture/clerkStub'))
vi.mock('./loadImportSheet', { spy: true })

it('says that the import did not load, and opens it on the next press', async () => {
  vi.spyOn(console, 'warn').mockImplementation(() => {})
  // Offline, so nothing loads the import ahead and the press meets the failure.
  vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
  vi.mocked(loadImportSheet).mockRejectedValueOnce(new TypeError('Failed to fetch'))
  await renderApp({ path: '/settings/import-export', db: openTestDb() })
  const button = page.getByRole('button', { name: IMPORT_TUNES })
  await button.click()
  const failure = page.getByRole('alert')
  await expect.element(failure).toHaveTextContent(SOMETHING_WENT_WRONG)
  await expect.element(importSheet.dialog()).not.toBeInTheDocument()
  await button.click()
  await expect.element(importSheet.pageNamed(IMPORT_TUNES)).toBeVisible()
  await expect.element(failure).not.toBeInTheDocument()
})

it("the browser's Back asks before it gives up an import, and leaves one with nothing given", async () => {
  const { router } = await renderApp({ path: '/lists', db: openTestDb(), browserHistory: true })
  const at = () => router.state.location.pathname
  const question = page.getByRole('alertdialog', { name: DISCARD_IMPORT_TITLE })
  const openImport = async () => {
    await router.navigate('/settings/import-export')
    await page.getByRole('button', { name: IMPORT_TUNES }).click()
    await expect.element(importSheet.pageNamed(IMPORT_TUNES)).toBeVisible()
  }
  await openImport()
  window.history.back()
  await expect.poll(at).toBe('/lists')
  await expect.element(importSheet.dialog()).not.toBeInTheDocument()

  await openImport()
  await importSheet.openPaste()
  await importSheet.pasteField().fill('Lost Girl')
  window.history.back()
  await question.getByRole('button', { name: CANCEL }).click()
  await expect.element(question).not.toBeInTheDocument()
  await expect.element(importSheet.pasteField()).toHaveValue('Lost Girl')
  window.history.back()
  await importSheet.discardReview()
  await expect.element(importSheet.dialog()).not.toBeInTheDocument()
  expect(at()).toBe('/settings/import-export')
  window.history.back()
  await expect.poll(at).toBe('/lists')
})
