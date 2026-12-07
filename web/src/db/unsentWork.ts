import { readFileDeleteStates } from './fileDeletes'
import { getLocalOnlyRows, readAccountDeletedAt } from './meta'
import { countUnsentChanges } from './outbox'
import { captureDurationMs, hasLocalAudio, NOT_UPLOADED_STATES } from './recordings'
import { scansLive } from './scans'
import type { CrosstuneDb } from './schema'
import type { LocalRecording, LocalScan } from './types'

/** A recording or scan, with what a screen needs to name it the way the app names it elsewhere. */
export type LocalOnlyItem =
  | {
      kind: 'recording'
      id: string
      /** Null for audio whose row this device no longer holds. */
      recording: LocalRecording | null
      tuneTitle: string | null
      durationMs: number | null
    }
  | { kind: 'scan'; id: string; position: number; tuneTitle: string | null }

async function describeRecordings(
  db: CrosstuneDb,
  ids: readonly string[],
  durations: ReadonlyMap<string, number | null>,
  { includeRowless }: { includeRowless: boolean },
): Promise<LocalOnlyItem[]> {
  const rows = await db.recordings.bulkGet([...ids])
  const tunes = await db.tunes.bulkGet(rows.map((row) => row?.tune_id ?? ''))
  const items: LocalOnlyItem[] = []
  rows.forEach((row, i) => {
    if (row?.deleted_at || (!row && !includeRowless)) return
    items.push({
      kind: 'recording',
      id: ids[i]!,
      recording: row ?? null,
      tuneTitle: tunes[i]?.title ?? null,
      durationMs: durations.get(ids[i]!) ?? row?.duration_ms ?? null,
    })
  })
  return items
}

async function describeScans(db: CrosstuneDb, ids: readonly string[]): Promise<LocalOnlyItem[]> {
  const scans = await db.scans.bulkGet([...ids])
  const live = await scansLive(db, scans)
  const tunes = await db.tunes.bulkGet(scans.map((scan) => scan?.tune_id ?? ''))
  const items: LocalOnlyItem[] = []
  scans.forEach((scan, i) => {
    if (!scan || !live[i]) return
    items.push({
      kind: 'scan',
      id: scan.id,
      position: scan.position,
      tuneTitle: tunes[i]?.title ?? null,
    })
  })
  return items
}

/** The recordings whose audio the server lacks, with the duration this device measured. */
async function findRecordingsServerLacks(
  db: CrosstuneDb,
): Promise<{ ids: string[]; durations: Map<string, number | null> }> {
  const files = await db.recording_files.where('local_state').anyOf(NOT_UPLOADED_STATES).toArray()
  const { confirmed } = await readFileDeleteStates(db, 'recordings')
  const unuploaded = files.filter((file) => !confirmed.has(file.id))
  // Held rows include scans, which must not read as recordings with no row.
  const heldIds = [...(await getLocalOnlyRows(db))]
  const heldRecordings = (await db.recordings.bulkGet(heldIds)).flatMap((row) =>
    row ? [row.id] : [],
  )
  return {
    ids: [...new Set([...unuploaded.map((file) => file.id), ...heldRecordings])],
    durations: new Map(unuploaded.map((file) => [file.id, file.local_duration_ms])),
  }
}

/** The captured scans whose image has not uploaded. */
async function findScansAwaitingUpload(db: CrosstuneDb): Promise<LocalScan[]> {
  const capturedScanIds = await db.scan_files.where('origin').equals('captured').primaryKeys()
  return (await db.scans.bulkGet(capturedScanIds)).filter(
    (scan): scan is LocalScan => scan?.state === 'pending_upload',
  )
}

/**
 * Lists the recordings and scans whose audio or image the server does not hold: not yet
 * uploaded, held by the plan limit, or refused. Call it before any clear, because these exist
 * only on this device. A recording whose delete the server confirmed is not listed.
 */
export async function listWorkServerLacks(db: CrosstuneDb): Promise<LocalOnlyItem[]> {
  const recordings = await findRecordingsServerLacks(db)
  const pendingScans = await findScansAwaitingUpload(db)
  return [
    ...(await describeRecordings(db, recordings.ids, recordings.durations, {
      includeRowless: true,
    })),
    ...(await describeScans(
      db,
      pendingScans.map((scan) => scan.id),
    )),
  ]
}

/** Whether `listWorkServerLacks` would list anything, stopping at the first item found. */
async function holdsWorkServerLacks(db: CrosstuneDb): Promise<boolean> {
  const recordings = await findRecordingsServerLacks(db)
  const rows = await db.recordings.bulkGet(recordings.ids)
  if (rows.some((row) => !row?.deleted_at)) return true
  return (await scansLive(db, await findScansAwaitingUpload(db))).some(Boolean)
}

/**
 * Lists every live recording and scan whose audio or image is stored on this device, uploaded
 * or not. Call it to show the person what deleting this device's data removes.
 */
export async function listAudioOnDevice(db: CrosstuneDb): Promise<LocalOnlyItem[]> {
  const files = (await db.recording_files.toArray()).filter(hasLocalAudio)
  const durations = new Map(files.map((file) => [file.id, file.local_duration_ms]))
  const recordings = await describeRecordings(
    db,
    files.map((file) => file.id),
    durations,
    { includeRowless: false },
  )
  const scanIds = await db.scan_files.toCollection().primaryKeys()
  return [...recordings, ...(await describeScans(db, scanIds))]
}

/**
 * Lists the captures still in progress that hold chunks, as recordings with no row. Call it
 * before offering to delete a database, so a capture that recovery left unfinished is shown
 * before its chunks go.
 */
export async function listUnfinishedCaptures(db: CrosstuneDb): Promise<LocalOnlyItem[]> {
  const capturing = await db.recording_files.where('local_state').equals('capturing').toArray()
  const [chunkCounts, tunes] = await Promise.all([
    Promise.all(
      capturing.map((file) => db.recording_chunks.where('recording_id').equals(file.id).count()),
    ),
    db.tunes.bulkGet(capturing.map((file) => file.tune_id ?? '')),
  ])
  return capturing.flatMap((file, i): LocalOnlyItem[] => {
    const chunks = chunkCounts[i]!
    if (chunks === 0) return []
    return [
      {
        kind: 'recording',
        id: file.id,
        recording: null,
        tuneTitle: file.tune_id ? (tunes[i]?.title ?? null) : null,
        durationMs: captureDurationMs(file, chunks),
      },
    ]
  })
}

/**
 * Whether a clear the person did not choose must keep this database: it holds work the server
 * lacks (a recording or scan it never received, or an edit still waiting to send), or its account
 * was deleted and it waits for the person's Delete on the account-deleted screen. Every guard
 * that might remove a database without the person asks this.
 */
export async function mustKeepDatabase(db: CrosstuneDb): Promise<boolean> {
  return (await readKeepReasons(db)).mustKeep
}

/** Why a database is kept, read once, for a screen that lists kept accounts. */
export type KeepReasons =
  | { mustKeep: true; deleted: true }
  | {
      /** The answer `mustKeepDatabase` gives. */
      mustKeep: boolean
      deleted: false
      /** It holds a recording or scan the server lacks, which a review can show. */
      holdsWorkServerLacks: boolean
    }

/**
 * Reads what decides whether a database is kept, stopping once the answer is known. Call it to
 * list kept accounts and tell what each holds; guards call `mustKeepDatabase`. A deleted
 * account is always kept, so what else it holds is not read.
 */
export async function readKeepReasons(db: CrosstuneDb): Promise<KeepReasons> {
  if ((await readAccountDeletedAt(db)) !== null) return { mustKeep: true, deleted: true }
  if (await holdsWorkServerLacks(db)) {
    return { mustKeep: true, deleted: false, holdsWorkServerLacks: true }
  }
  const [unsentChanges, scanAwaitingDelete] = await Promise.all([
    countUnsentChanges(db),
    holdsScanAwaitingDelete(db),
  ])
  return {
    mustKeep: unsentChanges > 0 || scanAwaitingDelete,
    deleted: false,
    holdsWorkServerLacks: false,
  }
}

/** A captured scan deleted here, such as with its tune, whose delete the server has not
 * confirmed. A refused delete brings it back only with the next pull, so no list names it, and
 * its image is the only copy until then. */
async function holdsScanAwaitingDelete(db: CrosstuneDb): Promise<boolean> {
  const { waiting } = await readFileDeleteStates(db, 'scans')
  if (waiting.size === 0) return false
  const captured = await db.scan_files.where('origin').equals('captured').primaryKeys()
  return captured.some((id) => waiting.has(id))
}
