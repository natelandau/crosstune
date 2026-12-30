import { loadReader } from './loadReader'
import type { Workbook } from './workbook'

/** Load the reader and its decompression library. Throws a `ReaderLoadError` when they do not load. */
export const loadWorkbookReader = () => loadReader(() => import('./readWorkbook'))

/**
 * Read an Excel file's bytes into its tabs, once the reader has loaded. Throws an
 * `ImportReadError` for a file that cannot be read, and a `ReaderLoadError` when the reader does
 * not load. Aborting `signal` stops it before the file is opened, which holds the page until it
 * ends.
 */
export async function openWorkbook(bytes: Uint8Array, signal?: AbortSignal): Promise<Workbook> {
  const { readWorkbook } = await loadWorkbookReader()
  signal?.throwIfAborted()
  return readWorkbook(bytes)
}
