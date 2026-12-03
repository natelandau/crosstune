import type { AudioFormat } from '../../usage/events'
import { addUploadedFile } from '../../commands/recordings'
import { getStorage } from '../../db/meta'
import type { CrosstuneDb } from '../../db/schema'
import { messageFor } from '../../ui/useAction'
import { formatBytes } from '../../text/format'
import { measureDuration } from '../capture/measureDuration'

export const NOT_AUDIO_ERROR = 'Choose an audio file.'
export const EMPTY_FILE_ERROR = 'This file is empty.'

/** A refusal from a batch of files, named for the file it refused. */
export const refusedFile = (name: string, message: string) => `${name}: ${message}`

/** Adds an audio file already on the device as a recording, filed under `tuneId` or unfiled, and
 * answers with its id. */
async function addAudioFile(db: CrosstuneDb, file: File, tuneId: string | null): Promise<string> {
  // The server refuses all three of these permanently; storing them would only leave a row
  // stuck waiting on an upload that can never succeed.
  if (!file.type.startsWith('audio/')) throw new Error(NOT_AUDIO_ERROR)
  if (file.size === 0) throw new Error(EMPTY_FILE_ERROR)
  // Read at the moment of the check, so a file picked right after the screen opens is held
  // to the cached limit rather than slipping past an unread one.
  const usage = await getStorage(db)
  if (usage && file.size > usage.max_file_bytes) {
    throw new Error(`Files are limited to ${formatBytes(usage.max_file_bytes)}.`)
  }
  // Measured here, before the upload, so the file can be played and trimmed to its real
  // length while it is still only on this device.
  const durationMs = await measureDuration(file)
  return addUploadedFile(db, file, {
    tuneId,
    label: file.name.replace(/\.[^.]+$/, ''),
    durationMs,
  })
}

const FORMAT_BY_EXTENSION: Record<string, AudioFormat> = {
  m4a: 'm4a',
  mp3: 'mp3',
  wav: 'wav',
  aif: 'aiff',
  aiff: 'aiff',
  flac: 'flac',
}

/** The plan's audio format for a file, from its extension. */
export function audioFormatOf(file: File): AudioFormat {
  const extension = /\.([^.]+)$/.exec(file.name)?.[1]?.toLowerCase() ?? ''
  return FORMAT_BY_EXTENSION[extension] ?? 'other'
}

export interface AddedAudioFiles {
  /** The files stored, in the order chosen, each with its recording's id. */
  added: { file: File; recordingId: string }[]
  /** The first refusal, named for its file when there were several. */
  refusal: string | null
  /** How many files came after the plan's room ran out. */
  notAdded: number
}

/**
 * Adds each file in turn, so one refusal never costs the rest of the batch, until `readRoom` gives
 * 0. It is read before each file, since a refused file takes no place and a sync can fill one. Null
 * is no limit.
 */
export async function addAudioFiles(
  db: CrosstuneDb,
  files: readonly File[],
  tuneId: string | null,
  readRoom: () => Promise<number | null>,
): Promise<AddedAudioFiles> {
  const added: AddedAudioFiles['added'] = []
  let refusal: string | null = null
  for (const [index, file] of files.entries()) {
    if ((await readRoom()) === 0) {
      return { added, refusal, notAdded: files.length - index }
    }
    try {
      added.push({ file, recordingId: await addAudioFile(db, file, tuneId) })
    } catch (caught) {
      const message = messageFor(caught)
      refusal ??= files.length > 1 ? refusedFile(file.name, message) : message
    }
  }
  return { added, refusal, notAdded: 0 }
}
