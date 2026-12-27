import { loadReader } from './loadReader'
import type { Workbook } from './workbook'

/**
 * Read an Excel file's bytes into its tabs. The reader and its decompression library load with
 * the first file. Throws an `ImportReadError` for a file that cannot be read, and a `ReaderLoadError`
 * when the reader does not load.
 */
export async function openWorkbook(bytes: Uint8Array): Promise<Workbook> {
  const { readWorkbook } = await loadReader(() => import('./readWorkbook'))
  return readWorkbook(bytes)
}
