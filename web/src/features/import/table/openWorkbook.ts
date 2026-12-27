import type { Workbook } from './workbook'

/**
 * Read an Excel file's bytes into its tabs. The reader and its decompression library load with
 * the first file. Throws a `WorkbookError` for a file that cannot be read.
 */
export async function openWorkbook(bytes: Uint8Array): Promise<Workbook> {
  const { readWorkbook } = await import('./readWorkbook')
  return readWorkbook(bytes)
}
