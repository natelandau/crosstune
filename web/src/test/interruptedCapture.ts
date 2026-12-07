import { appendChunk, beginCapture } from '../commands/recordings'
import { openDatabase } from '../db/schema'
import { STALE_CAPTURE_MS } from '../sync/transfers'

/**
 * Leaves an interrupted capture in `userId`'s database: one chunk, from a page that closed
 * before it finished. `lastChunkAt` defaults to a time recovery treats as abandoned. Resolves
 * with the chunk's bytes, to find them again in an export.
 */
export async function interruptedCapture(
  userId: string,
  { lastChunkAt = Date.now() - STALE_CAPTURE_MS - 1 }: { lastChunkAt?: number } = {},
): Promise<Uint8Array> {
  const bytes = new Uint8Array([7, 7, 7, 7])
  const id = crypto.randomUUID()
  const db = openDatabase(userId)
  try {
    await beginCapture(db, id, { tuneId: null, recordedAt: '2026-11-30T10:00:00.000Z' })
    await appendChunk(db, id, 0, new Blob([bytes], { type: 'audio/mp4' }))
    await db.recording_files.update(id, { last_chunk_at: lastChunkAt })
  } finally {
    db.close()
  }
  return bytes
}
