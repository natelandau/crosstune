import { loadReader } from './loadReader'
import type { Workbook } from './workbook'

/**
 * Read an Excel file's bytes into its tabs. The reader and its decompression library load with
 * the first file. Throws an `ImportReadError` for a file that cannot be read, and a `ReaderLoadError`
 * when the reader does not load. Aborting `signal` stops it before the file is opened, which holds
 * the page until it ends.
 */
export async function openWorkbook(bytes: Uint8Array, signal?: AbortSignal): Promise<Workbook> {
  const { readWorkbook } = await loadReader(() => import('./readWorkbook'))
  signal?.throwIfAborted()
  return readWorkbook(bytes)
}
