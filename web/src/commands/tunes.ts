import type { Mode, TuneStatus, TimeSignature } from '../api/vocabulary'
import type { CrosstuneDb } from '../db/schema'
import type { PlayerItem } from '../domain/playerItem'
import type { TuningsMap } from '../domain/instruments'
import { RowGoneError, TUNE_NOT_FOUND } from './messages'
import { clearRevivalHolds } from '../sync/revivalHolds'
import { deleteCascading } from './cascade'
import { nameFields } from './names'
import { deleteRecordings } from './recordings'
import { defined, newId, now, putRow, recordingTx, writeTx } from './write'

export interface TuneInput {
  title: string
  alternate_titles?: string[]
  genre?: string | null
  lyrics?: string | null
  key?: string | null
  tune_type?: string | null
  /** Known modes, and any stored ones this client does not offer, kept in their places. */
  modes?: (Mode | (string & {}))[]
  composer_names: string[]
  tunings?: TuningsMap
  part_structure?: string | null
  /** A known time signature, or a stored one this client does not offer, kept as it was. */
  time_signature?: TimeSignature | (string & {}) | null
  is_crooked?: boolean
}

export interface UserTuneInput {
  status: TuneStatus
  learned_from_names: string[]
  learned_on?: string | null
  notes?: string | null
}

export async function createTune(
  db: CrosstuneDb,
  tune: TuneInput,
  userTune: UserTuneInput,
): Promise<{ tuneId: string; userTuneId: string }> {
  const title = tune.title.trim()
  if (!title) throw new Error('A tune needs a title')
  const at = now()
  const tuneId = newId()
  const userTuneId = newId()
  await writeTx(db, async () => {
    await putRow(db, 'tunes', {
      id: tuneId,
      created_at: at,
      updated_at: at,
      deleted_at: null,
      server_seq: 0,
      title,
      alternate_titles: tune.alternate_titles ?? [],
      genre: tune.genre ?? null,
      lyrics: tune.lyrics ?? null,
      key: tune.key ?? null,
      tune_type: tune.tune_type ?? null,
      modes: tune.modes ?? [],
      ...nameFields('composer_names', tune.composer_names),
      tunings: tune.tunings ?? {},
      part_structure: tune.part_structure ?? null,
      time_signature: tune.time_signature ?? null,
      is_crooked: tune.is_crooked ?? false,
    })
    await putRow(db, 'user_tunes', {
      id: userTuneId,
      created_at: at,
      updated_at: at,
      deleted_at: null,
      server_seq: 0,
      tune_id: tuneId,
      status: userTune.status,
      ...nameFields('learned_from_names', userTune.learned_from_names),
      learned_on: userTune.learned_on ?? null,
      notes: userTune.notes ?? null,
      archived_at: null,
    })
  })
  return { tuneId, userTuneId }
}

export async function updateTune(
  db: CrosstuneDb,
  tuneId: string,
  patch: Partial<TuneInput>,
): Promise<void> {
  const changes = defined(patch)
  if (changes.title !== undefined) {
    changes.title = changes.title.trim()
    if (!changes.title) throw new Error('A tune needs a title')
  }
  await writeTx(db, async () => {
    const tune = await db.tunes.get(tuneId)
    if (!tune || tune.deleted_at) throw new RowGoneError(TUNE_NOT_FOUND)
    await putRow(db, 'tunes', {
      ...tune,
      ...changes,
      ...(changes.composer_names && nameFields('composer_names', changes.composer_names)),
      updated_at: now(),
    })
  })
}

export async function updateUserTune(
  db: CrosstuneDb,
  userTuneId: string,
  patch: Partial<UserTuneInput>,
): Promise<void> {
  const changes = defined(patch)
  await writeTx(db, async () => {
    const userTune = await db.user_tunes.get(userTuneId)
    if (!userTune || userTune.deleted_at) throw new RowGoneError(TUNE_NOT_FOUND)
    await putRow(db, 'user_tunes', {
      ...userTune,
      ...changes,
      ...(changes.learned_from_names &&
        nameFields('learned_from_names', changes.learned_from_names)),
      updated_at: now(),
    })
  })
}

/** Saves an edit to a tune and the musician's own row for it, both or neither. */
export async function updateTuneEntry(
  db: CrosstuneDb,
  ids: { tuneId: string; userTuneId: string },
  tune: Partial<TuneInput>,
  userTune: Partial<UserTuneInput>,
): Promise<void> {
  // Each update opens its own writeTx, which Dexie runs inside this one as a nested transaction.
  await writeTx(db, async () => {
    await updateTune(db, ids.tuneId, tune)
    await updateUserTune(db, ids.userTuneId, userTune)
  })
}

export async function setArchived(
  db: CrosstuneDb,
  userTuneId: string,
  archived: boolean,
): Promise<void> {
  const at = now()
  await writeTx(db, async () => {
    const userTune = await db.user_tunes.get(userTuneId)
    if (!userTune || userTune.deleted_at) throw new RowGoneError(TUNE_NOT_FOUND)
    await putRow(db, 'user_tunes', {
      ...userTune,
      archived_at: archived ? at : null,
      updated_at: at,
    })
  })
}

/** Pin one recording or link as what the tune plays in a list, or pass null to clear the pin. */
export async function setPlaySource(
  db: CrosstuneDb,
  userTuneId: string,
  source: PlayerItem | null,
): Promise<void> {
  await writeTx(db, async () => {
    const userTune = await db.user_tunes.get(userTuneId)
    if (!userTune || userTune.deleted_at) throw new RowGoneError(TUNE_NOT_FOUND)
    await putRow(db, 'user_tunes', {
      ...userTune,
      play_recording_id: source?.kind === 'recording' ? source.id : null,
      play_link_id: source?.kind === 'link' ? source.id : null,
      updated_at: now(),
    })
  })
}

/** Whether a tune delete also deletes the tune's recordings, which it otherwise keeps unfiled. */
export interface TuneDeleteOptions {
  deleteRecordings: boolean
}

/**
 * Delete a tune with its user tune, links, list entries, and scans. Its recordings stay,
 * unfiled, unless `deleteRecordings` is set: then each one the delete can remove gets its own
 * delete first, and a split parent a waiting piece still plays from stays, unfiled.
 */
export async function deleteTune(
  db: CrosstuneDb,
  tuneId: string,
  options: TuneDeleteOptions,
): Promise<void> {
  await deleteTunesById(db, [tuneId], options)
}

/**
 * Delete every tune in `tuneIds` as `deleteTune` does, in one transaction. The recordings of
 * all of them go in one delete, so a piece filed under one tune frees its parent under another.
 */
export async function deleteTunesById(
  db: CrosstuneDb,
  tuneIds: readonly string[],
  options: TuneDeleteOptions,
): Promise<void> {
  const at = now()
  await recordingTx(db, async () => {
    if (options.deleteRecordings) {
      const recordingIds = await db.recordings
        .where('tune_id')
        .anyOf([...tuneIds])
        .filter((row) => !row.deleted_at)
        .primaryKeys()
      await deleteRecordings(db, recordingIds, at)
    }
    for (const tuneId of tuneIds) await deleteCascading(db, 'tunes', tuneId, at)
    // A deleted tune is no longer held for a revival, so nothing it kept is sent again.
    await clearRevivalHolds(db, new Set(tuneIds))
  })
}
