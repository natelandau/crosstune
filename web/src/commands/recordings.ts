import {
  type Instrument,
  type IsolateEffect,
  type Mode,
  RECORDING_LIMITS,
  RECORDING_RANGES,
  type RecordingPrecision,
} from '../api/vocabulary'
import {
  deleteChunks,
  hasLocalAudio,
  holdsChunkedAudio,
  joinChunks,
  type LocalFileState,
  type RecordingFile,
} from '../db/recordings'
import { SLIPPERY_HILL_SOURCE_NAME } from '../constants'
import { pendingFor } from '../db/outbox'
import type { CrosstuneDb } from '../db/schema'
import type { LocalRecording } from '../db/types'
import type { Undo } from './bulk'
import { changedTunings, type TuningPatch } from '../domain/instruments'
import { holdsSplitAudio, waitsForCut } from '../domain/recordingLimits'
import { askToKeepStorage, isQuotaError } from '../platform/storage'
import { localIsoDate, localIsoTime } from '../text/localDate'
import {
  LINK_NOT_FOUND,
  RECORDED_DATE_FUTURE,
  RECORDED_DATE_INVALID,
  RECORDED_DATE_OFF_PERIOD,
  RECORDING_HELD,
  RECORDING_NOT_FOUND,
  TUNE_NOT_FOUND,
  RowGoneError,
} from './messages'
import { deleteCascading } from './cascade'
import { nameFields } from './names'
import { activeByPosition, defined, newId, nextPosition, now, putRow, recordingTx } from './write'

function emptyFile(id: string, overrides: Partial<RecordingFile> = {}): RecordingFile {
  return {
    id,
    blob: null,
    mime: null,
    bytes: 0,
    local_duration_ms: null,
    local_state: 'captured',
    error: null,
    blob_rev: null,
    blob_start_ms: 0,
    peaks: null,
    peaks_rev: null,
    last_chunk_at: null,
    tune_id: null,
    recorded_at: null,
    next_attempt_at: null,
    upload_attempts: 0,
    handoff: null,
    ...overrides,
  }
}

export function activeRecordingsForTune(
  db: CrosstuneDb,
  tuneId: string,
): Promise<LocalRecording[]> {
  return db.recordings.where('tune_id').equals(tuneId).toArray().then(activeByPosition)
}

/** Where a capture began, as the device reported it. */
export type RecordingPlace = { lat: number; lon: number; accuracyM: number | null }

async function putRecordingRow(
  db: CrosstuneDb,
  id: string,
  fields: {
    tuneId: string | null
    source: 'microphone' | 'upload' | 'import'
    label: string | null
    /** When the music was played, known only for a microphone recording. */
    recordedAt: string | null
    origin?: string
    originUrl?: string
    place?: RecordingPlace | null
  },
): Promise<string> {
  const at = now()
  const siblings = fields.tuneId ? await activeRecordingsForTune(db, fields.tuneId) : []
  return putRow(db, 'recordings', {
    id,
    created_at: at,
    updated_at: at,
    deleted_at: null,
    server_seq: 0,
    tune_id: fields.tuneId,
    label: fields.label,
    source: fields.source,
    origin: fields.origin ?? 'own',
    origin_url: fields.originUrl ?? null,
    notes: null,
    players: null,
    player_names: [],
    // Written now, as the API's import job does, so an edit pushed before the next pull keeps it.
    ...(fields.origin === 'slippery_hill'
      ? { source_name: SLIPPERY_HILL_SOURCE_NAME, source_url: fields.originUrl ?? null }
      : { source_name: null, source_url: null }),
    key: null,
    mode: null,
    tunings: {},
    place_name: null,
    place_id: null,
    place_origin: fields.place ? 'device' : null,
    split_from_id: null,
    split_id: null,
    split_size: null,
    created_by_split_id: null,
    split_completed_id: null,
    place_lat: fields.place?.lat ?? null,
    place_lon: fields.place?.lon ?? null,
    place_accuracy_m: fields.place?.accuracyM ?? null,
    // A microphone recording was added the moment it was played.
    added_at: fields.recordedAt ?? at,
    recorded_at: fields.recordedAt,
    recorded_precision: fields.recordedAt === null ? null : 'time',
    position: nextPosition(siblings),
    state: 'pending_upload',
    duration_ms: null,
    playback_mime: null,
    playback_bytes: null,
    error: null,
    trim_start_ms: 0,
    trim_end_ms: null,
    speed_percent: 100,
    pitch_cents: 0,
    source_duration_ms: null,
    playback_start_ms: null,
    playback_end_ms: null,
    playback_rev: null,
    peaks_rev: null,
    is_mono: null,
    isolate_effect: 'solo',
    isolate_pan_start: RECORDING_RANGES.isolate_pan_start.min,
    isolate_pan_end: RECORDING_RANGES.isolate_pan_end.max,
    isolate_low_hz: RECORDING_RANGES.isolate_low_hz.min,
    isolate_high_hz: RECORDING_RANGES.isolate_high_hz.max,
  })
}

export async function beginCapture(
  db: CrosstuneDb,
  id: string,
  fields: { tuneId: string | null; recordedAt: string },
): Promise<void> {
  await db.recording_files.put(
    emptyFile(id, {
      local_state: 'capturing',
      last_chunk_at: Date.now(),
      tune_id: fields.tuneId,
      recorded_at: fields.recordedAt,
    }),
  )
}

export async function appendChunk(
  db: CrosstuneDb,
  id: string,
  idx: number,
  blob: Blob,
): Promise<void> {
  await db.transaction('rw', db.recording_files, db.recording_chunks, async () => {
    const file = await db.recording_files.get(id)
    // A chunk that arrives after recovery already finished or cancelled the capture
    // (or for a capture that never began) has nowhere left to go.
    if (!file || file.local_state !== 'capturing') return
    await db.recording_chunks.put({ recording_id: id, idx, blob })
    await db.recording_files.update(id, { last_chunk_at: Date.now() })
  })
}

/** The name a new recording gets: when it started, as the local `YYYY-MM-DD HH:MM`. */
export function defaultRecordingLabel(recordedAt: string | Date): string {
  const d = new Date(recordedAt)
  return `${localIsoDate(d)} ${localIsoTime(d)}`
}

export async function finishCapture(
  db: CrosstuneDb,
  id: string,
  fields: {
    tuneId: string | null
    mime: string
    durationMs: number
    recordedAt: string
    /** Peaks captured live during recording; null when there is nothing to show until the
     * server builds its own, as after recovering a capture the tab never finished. */
    peaks: Uint8Array | null
    place?: RecordingPlace | null
  },
): Promise<string | null> {
  // The saved row's updated_at, or null when there was nothing left to finish.
  return recordingTx(db, async () => {
    const file = await db.recording_files.get(id)
    // A repeat finish, or one after cancelCapture, has nothing left to assemble.
    if (!file || file.local_state !== 'capturing') return null
    let bytes = 0
    await db.recording_chunks
      .where('recording_id')
      .equals(id)
      .each((chunk) => {
        bytes += chunk.blob.size
      })
    // The chunks stay as the stored audio: joining them here would need room for a second
    // copy, and a full device would then fail the save. joinCapturedChunks joins them later.
    await db.recording_files.put(
      emptyFile(id, {
        mime: fields.mime,
        bytes,
        chunked: true,
        local_duration_ms: fields.durationMs,
        peaks: fields.peaks,
      }),
    )
    return putRecordingRow(db, id, {
      tuneId: fields.tuneId,
      source: 'microphone',
      // Named for when it started, so a recording is never nameless in a list.
      label: defaultRecordingLabel(fields.recordedAt),
      recordedAt: fields.recordedAt,
      place: fields.place,
    })
  })
}

/**
 * Gives a saved recording the place from a fix that arrived after Stop. It writes only to a
 * recording whose row is still stamped `savedAt`, the updated_at its save wrote, and has no
 * place: any edit since, a cleared place included, wins over the fix.
 */
export async function fillCapturedPlace(
  db: CrosstuneDb,
  id: string,
  place: RecordingPlace,
  savedAt: string,
): Promise<void> {
  await recordingTx(db, async () => {
    const row = await db.recordings.get(id)
    if (!row || row.deleted_at || row.updated_at !== savedAt) return
    if (row.place_name || row.place_lat != null || row.place_lon != null) return
    await putRow(db, 'recordings', {
      ...row,
      place_lat: place.lat,
      place_lon: place.lon,
      place_accuracy_m: place.accuracyM,
      place_origin: 'device',
      updated_at: now(),
    })
    await requeueFailedUpload(db, id)
  })
}

/**
 * Replaces a finished capture's chunks with one stored blob, which reads faster. The write
 * needs room for a second copy of the audio until it commits, so a quota error leaves the
 * chunks as they are.
 */
export async function joinCapturedChunks(db: CrosstuneDb, id: string): Promise<void> {
  try {
    await db.transaction('rw', db.recording_files, db.recording_chunks, async () => {
      const file = await db.recording_files.get(id)
      if (!holdsChunkedAudio(file)) return
      const blob = await joinChunks(db.recording_files, db.recording_chunks, file)
      // A modify, not a put, so a state change that lands first is kept.
      await db.recording_files.update(id, { blob, bytes: blob.size, chunked: false })
      await deleteChunks(db, id)
    })
  } catch (error) {
    if (!isQuotaError(error)) throw error
  }
}

export async function cancelCapture(db: CrosstuneDb, id: string): Promise<void> {
  await recordingTx(db, async () => {
    const file = await db.recording_files.get(id)
    // A file that already finished (or was already cancelled) owns nothing here;
    // deleting it now would orphan the recordings row finishCapture just created.
    if (file && file.local_state !== 'capturing') return
    await deleteChunks(db, id)
    if (file) await db.recording_files.delete(id)
  })
}

export async function addUploadedFile(
  db: CrosstuneDb,
  file: File,
  fields: { tuneId: string | null; label: string | null; durationMs: number | null },
): Promise<string> {
  const id = newId()
  const mime = file.type || 'application/octet-stream'
  await recordingTx(db, async () => {
    await db.recording_files.put(
      emptyFile(id, { blob: file, mime, bytes: file.size, local_duration_ms: fields.durationMs }),
    )
    await putRecordingRow(db, id, {
      tuneId: fields.tuneId,
      source: 'upload',
      label: fields.label,
      // A file's modified time usually records a download or copy, not the playing.
      recordedAt: null,
    })
  })
  void askToKeepStorage()
  return id
}

/**
 * Saves a link's audio as a recording of its tune. Only the row is written: the server sees
 * `source: 'import'` on push and fetches the audio itself, so there is no file to upload.
 */
export async function addRecordingFromLink(db: CrosstuneDb, linkId: string): Promise<string> {
  let id = newId()
  await recordingTx(db, async () => {
    const link = await db.recording_links.get(linkId)
    if (!link || link.deleted_at) throw new RowGoneError(LINK_NOT_FOUND)
    // A second tap, or another device's push, must not queue a second import of one page.
    const saved = (await activeRecordingsForTune(db, link.tune_id)).find(
      (recording) => recording.origin_url === link.url,
    )
    if (saved) {
      id = saved.id
      return
    }
    await putRecordingRow(db, id, {
      tuneId: link.tune_id,
      source: 'import',
      // The server counts code points, so a cut by UTF-16 unit could split an emoji.
      label: link.title ? [...link.title].slice(0, RECORDING_LIMITS.label).join('') : null,
      recordedAt: null,
      origin: link.provider,
      originUrl: link.url,
    })
  })
  return id
}

/** A recorded date and its precision, both set, both null to clear them, or neither given. */
export type RecordedDatePatch =
  | { recorded_at: string; recorded_precision: RecordingPrecision }
  | { recorded_at: null; recorded_precision: null }
  | { recorded_at?: undefined; recorded_precision?: undefined }

export async function updateRecording(
  db: CrosstuneDb,
  id: string,
  patch: {
    label?: string | null
    tune_id?: string | null
    trim_start_ms?: number
    trim_end_ms?: number | null
    speed_percent?: number
    pitch_cents?: number
    notes?: string | null
    player_names?: string[]
    source_name?: string | null
    source_url?: string | null
    key?: string | null
    mode?: Mode | null
    place_name?: string | null
    place_lat?: number | null
    place_lon?: number | null
    place_accuracy_m?: number | null
    is_mono?: boolean | null
    isolate_effect?: IsolateEffect
    isolate_pan_start?: number
    isolate_pan_end?: number
    isolate_low_hz?: number
    isolate_high_hz?: number
  } & RecordedDatePatch,
): Promise<void> {
  checkRecordedDate(patch)
  await recordingTx(db, async () => {
    const row = await db.recordings.get(id)
    if (!row || row.deleted_at) throw new RowGoneError(RECORDING_NOT_FOUND)
    let position = row.position
    if (patch.tune_id !== undefined && patch.tune_id !== row.tune_id && patch.tune_id) {
      const tune = await db.tunes.get(patch.tune_id)
      if (!tune || tune.deleted_at) throw new RowGoneError(TUNE_NOT_FOUND)
      position = nextPosition(await activeRecordingsForTune(db, patch.tune_id))
    }
    const changes = defined<typeof patch>(patch)
    const next = {
      ...row,
      ...changes,
      ...(changes.player_names && nameFields('player_names', changes.player_names)),
      position,
    }
    // New coordinates are the musician's own pick: they carry no accuracy, unlink a saved
    // location, and make the origin `picked`, or none once the place is cleared.
    if (['place_lat', 'place_lon', 'place_accuracy_m'].some((key) => key in changes)) {
      next.place_accuracy_m = null
      next.place_id = null
      next.place_origin = next.place_lat != null && next.place_lon != null ? 'picked' : null
    }
    await putRow(db, 'recordings', { ...next, updated_at: now() })
    await requeueFailedUpload(db, id)
  })
}

/**
 * Changes one instrument's tuning or capo on a recording. It reads the stored tunings inside the
 * write, so two picks made in quick succession both survive. A pick that changes nothing queues
 * nothing.
 *
 * @returns The recording as it was before the change, or null when nothing changed.
 */
export async function updateRecordingTuning(
  db: CrosstuneDb,
  recordingId: string,
  instrument: Instrument,
  patch: TuningPatch,
): Promise<LocalRecording | null> {
  return recordingTx(db, async () => {
    const row = await db.recordings.get(recordingId)
    if (!row || row.deleted_at) throw new RowGoneError(RECORDING_NOT_FOUND)
    const tunings = changedTunings(row.tunings, instrument, patch)
    if (!tunings) return null
    await putRow(db, 'recordings', { ...row, tunings, updated_at: now() })
    await requeueFailedUpload(db, recordingId)
    return row
  })
}

/**
 * Files every recording in `ids` under `tuneId`, moving any filed under another tune, with
 * `updateRecording`'s checks. One deleted or missing since it was selected is skipped. `moved`
 * holds each recording the link changed, as it was before. The undo puts each back on its
 * earlier tune and place in it, or unfiled when that tune is gone or there was none.
 */
export async function linkRecordings(
  db: CrosstuneDb,
  ids: readonly string[],
  tuneId: string,
): Promise<{ moved: LocalRecording[]; undo: Undo }> {
  const moved: LocalRecording[] = []
  await recordingTx(db, async () => {
    for (const row of await db.recordings.bulkGet([...new Set(ids)])) {
      // One already filed here keeps its row as it is, so the link pushes no empty edit.
      if (!row || row.deleted_at || row.tune_id === tuneId) continue
      moved.push(row)
      await updateRecording(db, row.id, { tune_id: tuneId })
    }
  })
  const undo = () =>
    recordingTx(db, async () => {
      const at = now()
      for (const { id, tune_id, position } of moved) {
        const row = await db.recordings.get(id)
        if (!row || row.deleted_at) continue
        const earlier = tune_id ? await db.tunes.get(tune_id) : undefined
        const restore =
          !tune_id || (earlier && !earlier.deleted_at)
            ? { tune_id, position }
            : { tune_id: null, position: row.position }
        await putRow(db, 'recordings', { ...row, ...restore, updated_at: at })
        await requeueFailedUpload(db, id)
      }
    })
  return { moved, undo }
}

/** An edit re-pushes the row, so a failed upload gets a fresh attempt along with it. Call
 * inside recordingTx. */
export async function requeueFailedUpload(db: CrosstuneDb, id: string): Promise<void> {
  const file = await db.recording_files.get(id)
  if (file?.local_state === 'failed_upload') {
    await db.recording_files.update(id, { local_state: 'captured', error: null })
  }
}

// Matches the server's allowance for a device clock running ahead.
export const RECORDED_AT_LEEWAY_MS = 24 * 60 * 60 * 1000

/**
 * Refuses a recorded date push would refuse: a partial date is no more than a day ahead of
 * now, and a partial date is UTC midnight at the start of its year, month, or day.
 */
function checkRecordedDate(patch: RecordedDatePatch) {
  const { recorded_at: at, recorded_precision: precision } = patch
  if (at === undefined && precision === undefined) return
  if (at === null && precision === null) return
  // The type forbids these; the check stops an untyped caller, as `new Date(null)` is the epoch.
  if (typeof at !== 'string' || typeof precision !== 'string') {
    throw new Error(
      `${RECORDED_DATE_INVALID}: got recorded_at ${JSON.stringify(at)} and recorded_precision ${JSON.stringify(precision)}, expected both set or both null`,
    )
  }
  const date = new Date(at)
  if (Number.isNaN(date.getTime())) throw new Error(RECORDED_DATE_INVALID)
  // A time is a device's capture, so a fast clock must still sync; only a partial date is typed.
  if (precision === 'time') return
  if (date.getTime() > Date.now() + RECORDED_AT_LEEWAY_MS) throw new Error(RECORDED_DATE_FUTURE)
  const start = Date.UTC(
    date.getUTCFullYear(),
    precision === 'year' ? 0 : date.getUTCMonth(),
    precision === 'day' ? date.getUTCDate() : 1,
  )
  if (date.getTime() !== start) throw new Error(RECORDED_DATE_OFF_PERIOD)
}

/** Put a file back in the upload queue with a clean slate: no error, no backoff. */
async function requeueFile(db: CrosstuneDb, id: string): Promise<void> {
  await db.recording_files.update(id, {
    local_state: 'captured',
    error: null,
    upload_attempts: 0,
    next_attempt_at: null,
  })
}

/** Put a refused or backed-off upload at the front of the queue, so the next pass tries it now. A
 * recording the server refused goes out again first, since its file needs the row there. */
export async function retryUpload(db: CrosstuneDb, id: string): Promise<void> {
  await recordingTx(db, async () => {
    const file = await db.recording_files.get(id)
    if (file?.local_state !== 'failed_upload' && file?.local_state !== 'captured') return
    const row = await db.recordings.get(id)
    if (row && !row.deleted_at && row.server_seq === 0 && !(await pendingFor(db, 'recordings', id)))
      await putRow(db, 'recordings', { ...row, updated_at: now() })
    await requeueFile(db, id)
  })
}

/** Delete a recording, refused while a piece split from it still plays from its audio. */
export async function deleteRecording(db: CrosstuneDb, id: string): Promise<void> {
  await recordingTx(db, async () => {
    const row = await db.recordings.get(id)
    if (row && holdsSplitAudio(row, await waitingParentIds(db))) {
      throw new Error(RECORDING_HELD)
    }
    await deleteCascading(db, 'recordings', id, now())
  })
}

/**
 * Deletes every recording in `ids` it can. A split parent whose piece waits for its cut stays
 * and comes back in `held`, unless the same delete takes that piece. `at` lets a larger delete
 * stamp every row it removes with one time.
 */
export async function deleteRecordings(
  db: CrosstuneDb,
  ids: readonly string[],
  at: string = now(),
): Promise<{ deleted: string[]; held: string[] }> {
  const deleted: string[] = []
  const held: string[] = []
  await recordingTx(db, async () => {
    const unique = [...new Set(ids)]
    const waiting = await waitingParentIds(db, new Set(unique))
    for (const row of await db.recordings.bulkGet(unique)) {
      if (!row || row.deleted_at) continue
      if (holdsSplitAudio(row, waiting)) {
        held.push(row.id)
        continue
      }
      await deleteCascading(db, 'recordings', row.id, at)
      deleted.push(row.id)
    }
  })
  return { deleted, held }
}

/**
 * The parents of every live piece in `rows` still waiting for its cut, which plays from their
 * audio. `excludedPieceIds` are pieces about to be deleted, which no longer hold their parent.
 */
export function waitingParentIdsIn(
  rows: readonly LocalRecording[],
  excludedPieceIds: ReadonlySet<string> = new Set(),
): Set<string> {
  const ids = new Set<string>()
  for (const row of rows) {
    if (waitsForCut(row) && !excludedPieceIds.has(row.id)) ids.add(row.split_from_id!)
  }
  return ids
}

/** `waitingParentIdsIn` over the store, reading only the rows still processing. */
export async function waitingParentIds(
  db: CrosstuneDb,
  excludedPieceIds: ReadonlySet<string> = new Set(),
): Promise<Set<string>> {
  const processing = await db.recordings.where('state').equals('processing').toArray()
  return waitingParentIdsIn(processing, excludedPieceIds)
}

/**
 * The live recordings of `tuneIds` that a delete which also takes their recordings can remove.
 * A parent a waiting piece still plays from stays, unfiled; a waiting piece the same delete
 * removes holds no parent.
 */
export async function tuneDeleteRecordings(
  db: CrosstuneDb,
  tuneIds: readonly string[],
): Promise<LocalRecording[]> {
  const live = activeByPosition(
    await db.recordings
      .where('tune_id')
      .anyOf([...tuneIds])
      .toArray(),
  )
  const waiting = await waitingParentIds(db, new Set(live.map((row) => row.id)))
  return live.filter((row) => !holdsSplitAudio(row, waiting))
}

export async function setFileState(
  db: CrosstuneDb,
  id: string,
  state: LocalFileState,
  error: string | null = null,
): Promise<void> {
  await db.recording_files.update(id, { local_state: state, error })
}

export async function storeDownloadedBlob(
  db: CrosstuneDb,
  id: string,
  blob: Blob,
  mime: string,
  rev: string,
  startMs: number,
): Promise<void> {
  await db.transaction('rw', db.recording_files, db.recording_chunks, async () => {
    const file = (await db.recording_files.get(id)) ?? emptyFile(id)
    // The download replaces a captured original the server already holds.
    await deleteChunks(db, id)
    await db.recording_files.put({
      ...file,
      blob,
      chunked: false,
      mime,
      bytes: blob.size,
      local_state: 'downloaded',
      error: null,
      blob_rev: rev,
      blob_start_ms: startMs,
    })
  })
}

/** Store a fetched waveform against the revision it was built for. */
export async function storePeaks(
  db: CrosstuneDb,
  id: string,
  peaks: Uint8Array,
  rev: string,
): Promise<void> {
  await db.transaction('rw', db.recording_files, async () => {
    const file = (await db.recording_files.get(id)) ?? emptyFile(id)
    await db.recording_files.put({ ...file, peaks, peaks_rev: rev })
  })
}

/** Drop cached audio that can be fetched again. Only a blob the server can
 * actually serve back (its recording is `ready`) exists anywhere else; a recording
 * still queued, blocked, failed, or not yet transcoded is the only copy. */
export async function clearDownloadedBlobs(db: CrosstuneDb): Promise<void> {
  await db.transaction('rw', db.recording_files, db.recording_chunks, db.recordings, async () => {
    // Keys only, so the blobs being dropped are never read.
    const ids = await db.recording_files
      .where('local_state')
      .anyOf(['uploaded', 'downloaded'])
      .primaryKeys()
    const rows = await db.recordings.bulkGet(ids)
    for (const [i, id] of ids.entries()) {
      const row = rows[i]
      if (!row || row.deleted_at || row.state !== 'ready') continue
      await db.recording_files.update(id, { blob: null, bytes: 0, chunked: false })
      await deleteChunks(db, id)
    }
  })
}

export async function localAudioBytes(db: CrosstuneDb): Promise<number> {
  let bytes = 0
  // A cursor over the blob-bearing rows only, rather than materializing the whole table:
  // there is no index for "has a blob", so this still visits every row, but never holds
  // more than one in memory at a time.
  await db.recording_files.filter(hasLocalAudio).each((f) => {
    bytes += f.bytes
  })
  return bytes
}
