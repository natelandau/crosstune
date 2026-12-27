import type { DelimitedSource } from './table/parseDelimited'

/**
 * How to cut the text of a file, by its name: a CSV or TSV file is always a table, and a TXT file
 * is read as a paste is. Null for a file of any other kind.
 */
export function textSourceOf(fileName: string): DelimitedSource | null {
  if (/\.[ct]sv$/i.test(fileName)) return 'file'
  return /\.txt$/i.test(fileName) ? 'paste' : null
}

/**
 * A text file's contents: UTF-16 when it opens with a UTF-16 byte-order mark, as Notepad saves
 * "Unicode", and UTF-8 otherwise. The decoder drops the mark either way.
 */
export async function readTextFile(file: File): Promise<string> {
  const bytes = new Uint8Array(await file.arrayBuffer())
  const encoding =
    bytes[0] === 0xff && bytes[1] === 0xfe
      ? 'utf-16le'
      : bytes[0] === 0xfe && bytes[1] === 0xff
        ? 'utf-16be'
        : 'utf-8'
  return new TextDecoder(encoding).decode(bytes)
}
