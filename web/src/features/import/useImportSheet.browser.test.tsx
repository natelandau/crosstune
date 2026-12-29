import { expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { openTestDb } from '../../test/db'
import { importSheet } from '../../test/importSheet'
import { renderApp } from '../../test/renderApp'
import { SOMETHING_WENT_WRONG } from '../../ui/useAction'
import { IMPORT_TUNES } from './importCopy'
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
