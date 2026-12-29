import { holdPageReload } from '../../../platform/pageReload'
import { whenIdle } from '../../../platform/whenIdle'
import { loadMarkdownReader } from './markdownTable'
import { loadWorkbookReader } from './openWorkbook'

/**
 * Load the readers of tables before a file or a text needs them, once the page is idle. An import
 * stays open across a deploy, which removes the files of the version that the page runs.
 *
 * A failure is dropped here: a file or a text that needs the reader loads it again, and says so
 * when it still does not load. Does nothing offline, as a browser can remember a failed load.
 */
export async function preloadReaders(): Promise<void> {
  await whenIdle()
  if (!navigator.onLine) return
  // The import can close first, and a page that nothing holds reloads for a file that did not load.
  const release = holdPageReload()
  await Promise.allSettled([loadWorkbookReader(), loadMarkdownReader()])
  release()
}
