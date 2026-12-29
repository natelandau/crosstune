import { expect, it, vi } from 'vitest'
import { reloadOnMissingFile } from '../../../platform/missingFileReload'
import { ReaderLoadError } from './loadReader'
import { loadMarkdownReader } from './markdownTable'
import { loadWorkbookReader } from './openWorkbook'
import { preloadReaders } from './preloadReaders'

vi.mock('./markdownTable', { spy: true })
vi.mock('./openWorkbook', { spy: true })

it('never reloads the page for a reader that does not load early', async () => {
  const page = new EventTarget()
  const reload = vi.fn()
  reloadOnMissingFile(page, {
    online: () => true,
    now: () => 1_000_000,
    storage: { getItem: () => null, setItem: () => {} },
    reload,
  })
  // As Vite does: the event first, then the failed import.
  const fail = async () => {
    await Promise.resolve()
    page.dispatchEvent(new Event('vite:preloadError', { cancelable: true }))
    throw new ReaderLoadError(new TypeError())
  }
  vi.mocked(loadWorkbookReader).mockImplementationOnce(fail)
  vi.mocked(loadMarkdownReader).mockImplementationOnce(fail)
  await preloadReaders()
  // A released hold acts one step later.
  await new Promise((resolve) => setTimeout(resolve))
  expect(loadWorkbookReader).toHaveBeenCalledTimes(1)
  expect(loadMarkdownReader).toHaveBeenCalledTimes(1)
  expect(reload).not.toHaveBeenCalled()
  // The page is free again for a file that someone needs.
  page.dispatchEvent(new Event('vite:preloadError', { cancelable: true }))
  expect(reload).toHaveBeenCalledTimes(1)
})
