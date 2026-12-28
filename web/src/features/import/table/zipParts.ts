import { Inflate } from 'fflate'
import { lowerAscii } from '../list/characters'
import { ImportReadError } from '../importReadError'

/** The most bytes that the parts of one workbook unpack to, all together. */
const UNPACKED_LIMIT = 50_000_000

// A workbook has a few parts for each tab and image. Many tabs can name entries that share one
// packed part, and each is unpacked and parsed.
const MOST_ENTRIES = 10_000

// Deflate grows data at most about 1,000 times, so one push stays far under the limit.
const PACKED_CHUNK_BYTES = 4_096

const LOCAL_HEADER = 0x04034b50
const LOCAL_HEADER_BYTES = 30
const CENTRAL_HEADER = 0x02014b50
const CENTRAL_HEADER_BYTES = 46
const END_OF_CENTRAL_DIRECTORY = 0x06054b50
const END_OF_CENTRAL_DIRECTORY_BYTES = 22
const LONGEST_COMMENT = 0xffff

const STORED = 0
const DEFLATED = 8

interface PackedPart {
  method: number
  packedSize: number
  headerStart: number
}

/** The name of a part, for comparison. Two names that differ only in case are one part. */
export function partKey(name: string): string {
  return lowerAscii(name)
}

/** The numbers of a zip file. Reading past its end means that the file is damaged. */
class ZipBytes {
  readonly #view: DataView

  constructor(bytes: Uint8Array) {
    this.#view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
  }

  get length(): number {
    return this.#view.byteLength
  }

  uint16(offset: number): number {
    this.#check(offset, 2)
    return this.#view.getUint16(offset, true)
  }

  uint32(offset: number): number {
    this.#check(offset, 4)
    return this.#view.getUint32(offset, true)
  }

  slice(start: number, length: number): Uint8Array {
    this.#check(start, length)
    return new Uint8Array(this.#view.buffer, this.#view.byteOffset + start, length)
  }

  #check(offset: number, length: number): void {
    if (offset < 0 || offset + length > this.length)
      throw new ImportReadError('workbook', 'not_a_workbook')
  }
}

function findEndOfCentralDirectory(zip: ZipBytes): number {
  const last = zip.length - END_OF_CENTRAL_DIRECTORY_BYTES
  for (let offset = last; offset >= Math.max(0, last - LONGEST_COMMENT); offset -= 1) {
    if (zip.uint32(offset) === END_OF_CENTRAL_DIRECTORY) return offset
  }
  throw new ImportReadError('workbook', 'not_a_workbook')
}

function readCentralDirectory(zip: ZipBytes): Map<string, PackedPart> {
  const end = findEndOfCentralDirectory(zip)
  const count = zip.uint16(end + 10)
  if (count > MOST_ENTRIES) throw new ImportReadError('workbook', 'too_large')
  let offset = zip.uint32(end + 16)
  const parts = new Map<string, PackedPart>()
  const decoder = new TextDecoder()
  for (let index = 0; index < count; index += 1) {
    if (zip.uint32(offset) !== CENTRAL_HEADER)
      throw new ImportReadError('workbook', 'not_a_workbook')
    const nameLength = zip.uint16(offset + 28)
    const name = decoder.decode(zip.slice(offset + CENTRAL_HEADER_BYTES, nameLength))
    // Some Windows programs write the folders of a name with a backslash.
    parts.set(partKey(name.replaceAll('\\', '/')), {
      method: zip.uint16(offset + 10),
      packedSize: zip.uint32(offset + 20),
      headerStart: zip.uint32(offset + 42),
    })
    offset += CENTRAL_HEADER_BYTES + nameLength + zip.uint16(offset + 30) + zip.uint16(offset + 32)
  }
  return parts
}

/** True for an error that fflate throws for data it cannot unpack. */
function isInflateError(error: unknown): boolean {
  return error instanceof Error && 'code' in error && typeof error.code === 'number'
}

function inflate(packed: Uint8Array, onBytes: (bytes: Uint8Array) => void): void {
  const stream = new Inflate(onBytes)
  try {
    for (let start = 0; start < packed.length; start += PACKED_CHUNK_BYTES) {
      const end = start + PACKED_CHUNK_BYTES
      stream.push(packed.subarray(start, end), end >= packed.length)
    }
  } catch (error) {
    if (isInflateError(error)) throw new ImportReadError('workbook', 'not_a_workbook')
    throw error
  }
}

function joinBytes(chunks: readonly Uint8Array[]): Uint8Array {
  const joined = new Uint8Array(chunks.reduce((length, chunk) => length + chunk.length, 0))
  let offset = 0
  for (const chunk of chunks) {
    joined.set(chunk, offset)
    offset += chunk.length
  }
  return joined
}

/**
 * The parts of a zip file, unpacked one at a time. The bytes that come out of all of them count
 * together, because the size that a part declares can be false.
 */
export class ZipParts {
  readonly #zip: ZipBytes
  readonly #parts: ReadonlyMap<string, PackedPart>
  readonly #unpacked = new Map<string, Uint8Array>()
  #unpackedBytes = 0

  constructor(bytes: Uint8Array) {
    this.#zip = new ZipBytes(bytes)
    this.#parts = readCentralDirectory(this.#zip)
  }

  /** Unpack a part, or give its bytes again. Throws an `ImportReadError` when it cannot be read. */
  read(name: string): Uint8Array {
    const key = partKey(name)
    const known = this.#unpacked.get(key)
    if (known) return known
    const part = this.#parts.get(key)
    if (!part) throw new ImportReadError('workbook', 'not_a_workbook')
    const bytes = this.#unpack(part)
    this.#unpacked.set(key, bytes)
    return bytes
  }

  #unpack({ method, packedSize, headerStart }: PackedPart): Uint8Array {
    if (this.#zip.uint32(headerStart) !== LOCAL_HEADER)
      throw new ImportReadError('workbook', 'not_a_workbook')
    const nameAndExtraLength =
      this.#zip.uint16(headerStart + 26) + this.#zip.uint16(headerStart + 28)
    const start = headerStart + LOCAL_HEADER_BYTES + nameAndExtraLength
    const packed = this.#zip.slice(start, packedSize)

    if (method === STORED) {
      this.#count(packed)
      return packed
    }
    if (method !== DEFLATED) throw new ImportReadError('workbook', 'not_a_workbook')
    const chunks: Uint8Array[] = []
    inflate(packed, (chunk) => {
      this.#count(chunk)
      chunks.push(chunk)
    })
    return joinBytes(chunks)
  }

  #count(bytes: Uint8Array): void {
    this.#unpackedBytes += bytes.length
    if (this.#unpackedBytes > UNPACKED_LIMIT) throw new ImportReadError('workbook', 'too_large')
  }
}
