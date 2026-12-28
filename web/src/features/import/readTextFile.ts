import { replaceUnstorableCharacters } from './replaceUnstorableCharacters'
import type { DelimitedSource } from './table/parseDelimited'

/**
 * How to cut the text of a file, by its name: a CSV or TSV file is always a table, and a TXT file
 * is read as a paste is. Null for a file of any other kind.
 */
export function textSourceOf(fileName: string): DelimitedSource | null {
  if (/\.[ct]sv$/i.test(fileName)) return 'file'
  return /\.txt$/i.test(fileName) ? 'paste' : null
}

/** The encoding that the byte-order mark at the start names, or null with no mark. */
function encodingOfMark(bytes: Uint8Array): string | null {
  if (bytes[0] === 0xff && bytes[1] === 0xfe) return 'utf-16le'
  if (bytes[0] === 0xfe && bytes[1] === 0xff) return 'utf-16be'
  return bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf ? 'utf-8' : null
}

/**
 * A text file's contents, in the encoding of its byte-order mark, which the decoder drops. A file
 * with no mark is UTF-8, or Windows-1252, as Excel on Windows saves a CSV file, when its bytes are
 * not valid UTF-8. The server can store every character of it.
 */
export async function readTextFile(file: File): Promise<string> {
  return replaceUnstorableCharacters(await decodeTextFile(file))
}

async function decodeTextFile(file: File): Promise<string> {
  const bytes = new Uint8Array(await file.arrayBuffer())
  const encoding = encodingOfMark(bytes)
  if (encoding) return new TextDecoder(encoding).decode(bytes)
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(bytes)
  } catch (error) {
    // The decoder throws this, and only this, for bytes that are not valid.
    if (error instanceof TypeError) return new TextDecoder('windows-1252').decode(bytes)
    throw error
  }
}
