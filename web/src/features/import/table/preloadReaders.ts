import { loadAhead } from '../../../platform/loadAhead'
import { loadMarkdownReader } from './markdownTable'
import { loadWorkbookReader } from './openWorkbook'

/**
 * Load the readers of tables before a file or a text needs them. An import stays open across a
 * deploy, which removes the files of the version that the page runs.
 */
export function preloadReaders(): Promise<void> {
  return loadAhead([loadWorkbookReader, loadMarkdownReader])
}
