import type { PlaylistTrack } from '../../../api/types'
import type { FailedReadCause, PlaylistOutcome, SyncEngine } from '../../../sync/types'
import { foundTune, type FoundTune } from '../foundTune'
import { IMPORT_LIMIT } from '../review/reviewModel'
import { cleanTrackTitle } from '../trackTitle'
import { waitFor } from './waitFor'

/** The most waits for one part before the read stops. */
const MOST_WAITS = 3
const DEFAULT_WAIT_SECONDS = 5
const LONGEST_WAIT_SECONDS = 60

/** A service can hold back tracks part after part, and then the read would never end. */
const MOST_EMPTY_PARTS = 3

/** Why a read ended before the end of the playlist. */
type PlaylistStop = Exclude<PlaylistOutcome['kind'], 'ok' | 'wait'>

/** The tunes of a playlist that were read so far. */
export interface PlaylistRead {
  /** Null when the service gave none. */
  name: string | null
  tunes: FoundTune[]
  /** Where the part that was not read starts. Null at the end of the playlist. */
  position: string | null
  /** Null for a whole read: to the end, or to the most tunes that one import can hold. */
  stop: PlaylistStop | null
  /** Why a read with the stop `failed` did, where it is known. */
  cause?: FailedReadCause
}

const NOTHING_READ: PlaylistRead = { name: null, tunes: [], position: null, stop: null }

/**
 * Read the tracks of a playlist, part after part, in their order. A busy service is asked again
 * after its wait. A read that stops keeps its tunes, and `from` goes on from there.
 */
export async function readPlaylist(
  url: string,
  {
    send,
    signal,
    from = NOTHING_READ,
    onProgress,
  }: {
    send: SyncEngine['readPlaylist']
    signal: AbortSignal
    from?: PlaylistRead
    /** Called with the number of tunes so far. */
    onProgress?: (count: number) => void
  },
): Promise<PlaylistRead> {
  let read: PlaylistRead = { ...from, stop: null, cause: undefined }
  let emptyParts = 0
  do {
    const part = await readPart(url, read.position, send, signal)
    if (part.kind === 'failed') return { ...read, stop: part.kind, cause: part.cause }
    if (part.kind !== 'ok') return { ...read, stop: part.kind }
    read = {
      name: read.name ?? (part.name?.trim() || null),
      tunes: [...read.tunes, ...part.tracks.map(tuneOfTrack)],
      position: part.nextPosition,
      stop: null,
    }
    onProgress?.(read.tunes.length)
    emptyParts = part.tracks.length === 0 ? emptyParts + 1 : 0
    if (read.position !== null && emptyParts === MOST_EMPTY_PARTS) {
      return { ...read, stop: 'failed' }
    }
  } while (read.position !== null && read.tunes.length < IMPORT_LIMIT)
  return read
}

async function readPart(
  url: string,
  position: string | null,
  send: SyncEngine['readPlaylist'],
  signal: AbortSignal,
): Promise<Exclude<PlaylistOutcome, { kind: 'wait' }>> {
  for (let waits = 0; !signal.aborted; waits += 1) {
    const outcome = await send(url, position, signal)
    if (outcome.kind !== 'wait') return outcome
    const seconds = outcome.waitSeconds ?? DEFAULT_WAIT_SECONDS
    if (waits === MOST_WAITS || seconds > LONGEST_WAIT_SECONDS) break
    await waitFor(seconds * 1000, signal)
  }
  return { kind: 'failed' }
}

function tuneOfTrack({ title, performer, url }: PlaylistTrack): FoundTune {
  return foundTune(cleanTrackTitle(title), {
    performer,
    links: url === null ? [] : [{ url, title }],
    source: title,
  })
}
