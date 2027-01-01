import { INSTRUMENTS, MODES, TUNE_LIMITS, type Instrument } from '../api/vocabulary'
import type { Table } from 'dexie'
import type { CrosstuneDb } from '../db/schema'
import type { LocalTune, LocalUserTune } from '../db/types'
import { activeItems, createList, deleteList, itemIdsOfSameTunes, restoreListItems } from './lists'
import { setTuning, tuningEntry, tuningsMap } from '../domain/instruments'
import { LIST_NOT_FOUND, TUNE_NOT_FOUND, TUNE_NOT_IN_LIST, RowGoneError } from './messages'
import { deleteCascading } from './cascade'
import { nameFields } from './names'
import { sameList } from '../text/lists'
import { applyNameChange, type NameListChange } from '../text/names'
import {
  deleteTunesById,
  type TuneDeleteOptions,
  type TuneInput,
  type UserTuneInput,
} from './tunes'
import { newId, nextPosition, now, putRow, recordingTx, writeTx } from './write'

export type Undo = () => Promise<void>

/**
 * A tune's modes after a batch writes `modes`, the known modes it sets: they take the place of the
 * first known mode, or the first place when there is none, and replace every other known mode.
 * Each stored mode this client does not know keeps its place.
 */
function batchModes(stored: readonly string[], modes: readonly string[]): string[] {
  const isKnown = (mode: string) => MODES.some((known) => known === mode)
  const unknown = stored.filter((mode) => !isKnown(mode))
  // Every mode before the first known one is unknown, so this is also its place among them.
  const at = Math.max(stored.findIndex(isKnown), 0)
  return [...unknown.slice(0, at), ...modes, ...unknown.slice(at)].slice(0, TUNE_LIMITS.modes)
}

/** Fields that describe many tunes at once; per-tune text such as titles and notes is left out. */
export interface BulkPatch {
  /** `modes` sets each tune's known modes; its modes this client does not know stay. */
  tune?: Partial<Omit<TuneInput, 'title' | 'alternate_titles' | 'tunings' | 'composer_names'>> & {
    /** Names added to and removed from each tune's own composers. */
    composer_names?: NameListChange
  }
  userTune?: Partial<Omit<UserTuneInput, 'notes' | 'learned_from_names'>> & {
    /** Names added to and removed from each tune's own learned-from names. */
    learned_from_names?: NameListChange
  }
  /** A tuning per instrument; null clears it. Capos and other instruments are kept. */
  tunings?: Partial<Record<Instrument, string | null>>
}

/** The previous values of the fields a bulk write changed on one row. */
export type Snapshot =
  | { table: 'tunes'; id: string; before: Partial<LocalTune> }
  | { table: 'user_tunes'; id: string; before: Partial<LocalUserTune> }

function unique(ids: readonly string[]): string[] {
  return [...new Set(ids)]
}

/** Every row for `ids` in one read, in order; throws `missing` when any is absent or deleted. */
async function liveRows<T extends { deleted_at: string | null }>(
  table: Table<T, string>,
  ids: readonly string[],
  missing: string,
): Promise<T[]> {
  const rows = await table.bulkGet([...ids])
  return rows.map((row) => {
    if (!row || row.deleted_at) throw new RowGoneError(missing)
    return row
  })
}

/** Equal values, comparing arrays such as a tune's modes element by element. */
export function same(a: unknown, b: unknown): boolean {
  if (Array.isArray(a) && Array.isArray(b)) return sameList<unknown>(a, b)
  return a === b
}

function isOwnKey<T extends object>(value: T, key: string): key is Extract<keyof T, string> {
  return Object.hasOwn(value, key)
}

/** The patch entries that would change the row, skipping undefined, which means keep. */
function changes<T extends object>(row: T, patch: Partial<T>): Partial<T> {
  const changed: Partial<T> = {}
  for (const key of Object.keys(patch)) {
    if (!isOwnKey(patch, key)) continue
    const value = patch[key]
    if (value !== undefined && !same(row[key], value)) changed[key] = value
  }
  return changed
}

function previous<T extends object>(row: T, changed: Partial<T>): Partial<T> {
  const before: Partial<T> = {}
  for (const key of Object.keys(changed)) if (isOwnKey(changed, key)) before[key] = row[key]
  return before
}

/**
 * Write back each snapshot's fields onto the row as it is now, so edits made to other
 * fields since the bulk write survive. A row deleted since is skipped.
 */
async function restoreFields(db: CrosstuneDb, snapshots: readonly Snapshot[]): Promise<void> {
  if (snapshots.length === 0) return
  await writeTx(db, async () => {
    const at = now()
    for (const snapshot of snapshots) {
      if (snapshot.table === 'tunes') {
        const row = await db.tunes.get(snapshot.id)
        if (!row || row.deleted_at) continue
        await putRow(db, 'tunes', { ...row, ...snapshot.before, updated_at: at })
      } else {
        const row = await db.user_tunes.get(snapshot.id)
        if (!row || row.deleted_at) continue
        await putRow(db, 'user_tunes', { ...row, ...snapshot.before, updated_at: at })
      }
    }
  })
}

export async function updateTunes(
  db: CrosstuneDb,
  userTuneIds: readonly string[],
  patch: BulkPatch,
): Promise<Undo> {
  const { composer_names: composerChange, ...tunePatch }: NonNullable<BulkPatch['tune']> =
    patch.tune ?? {}
  const {
    learned_from_names: learnedFromChange,
    ...userTunePatch
  }: NonNullable<BulkPatch['userTune']> = patch.userTune ?? {}
  const snapshots: Snapshot[] = []
  await writeTx(db, async () => {
    const at = now()
    for (const userTuneId of unique(userTuneIds)) {
      const userTune = await db.user_tunes.get(userTuneId)
      if (!userTune || userTune.deleted_at) throw new RowGoneError(TUNE_NOT_FOUND)
      const tune = await db.tunes.get(userTune.tune_id)
      if (!tune || tune.deleted_at) throw new RowGoneError(TUNE_NOT_FOUND)

      let rowPatch: Partial<LocalTune> = composerChange
        ? {
            ...tunePatch,
            ...nameFields('composer_names', applyNameChange(tune.composer_names, composerChange)),
          }
        : tunePatch
      if (tunePatch.modes)
        rowPatch = { ...rowPatch, modes: batchModes(tune.modes, tunePatch.modes) }
      const { tunings: tuningsPatch } = patch
      if (tuningsPatch) {
        const touched = INSTRUMENTS.filter((instrument) => {
          const tuning = tuningsPatch[instrument]
          return tuning !== undefined && tuningEntry(tune.tunings, instrument).tuning !== tuning
        })
        if (touched.length > 0) {
          let tunings = tuningsMap(tune.tunings)
          for (const instrument of touched) {
            tunings = setTuning(tunings, instrument, { tuning: tuningsPatch[instrument] })
          }
          rowPatch = { ...rowPatch, tunings }
        }
      }
      const tuneChanges = changes(tune, rowPatch)
      if (Object.keys(tuneChanges).length > 0) {
        snapshots.push({ table: 'tunes', id: tune.id, before: previous(tune, tuneChanges) })
        await putRow(db, 'tunes', {
          ...tune,
          ...tuneChanges,
          updated_at: at,
        })
      }

      const userTuneRowPatch: Partial<LocalUserTune> = learnedFromChange
        ? {
            ...userTunePatch,
            ...nameFields(
              'learned_from_names',
              applyNameChange(userTune.learned_from_names, learnedFromChange),
            ),
          }
        : userTunePatch
      const userTuneChanges = changes(userTune, userTuneRowPatch)
      if (Object.keys(userTuneChanges).length > 0) {
        snapshots.push({
          table: 'user_tunes',
          id: userTune.id,
          before: previous(userTune, userTuneChanges),
        })
        await putRow(db, 'user_tunes', {
          ...userTune,
          ...userTuneChanges,
          updated_at: at,
        })
      }
    }
  })
  return () => restoreFields(db, snapshots)
}

export async function setArchivedMany(
  db: CrosstuneDb,
  userTuneIds: readonly string[],
  archived: boolean,
): Promise<Undo> {
  const snapshots: Snapshot[] = []
  await writeTx(db, async () => {
    const at = now()
    for (const userTune of await liveRows(db.user_tunes, unique(userTuneIds), TUNE_NOT_FOUND)) {
      const { id } = userTune
      if ((userTune.archived_at !== null) === archived) continue
      snapshots.push({ table: 'user_tunes', id, before: { archived_at: userTune.archived_at } })
      await putRow(db, 'user_tunes', {
        ...userTune,
        archived_at: archived ? at : null,
        updated_at: at,
      })
    }
  })
  return () => restoreFields(db, snapshots)
}

/**
 * Delete the tunes behind the given user tunes, each as `deleteTune` does, and return how many
 * tunes it deleted. There is no undo: the delete reaches every device.
 */
export async function deleteTunes(
  db: CrosstuneDb,
  userTuneIds: readonly string[],
  options: TuneDeleteOptions,
): Promise<number> {
  return recordingTx(db, async () => {
    const userTunes = await liveRows(db.user_tunes, unique(userTuneIds), TUNE_NOT_FOUND)
    const tuneIds = [...new Set(userTunes.map((userTune) => userTune.tune_id))]
    await deleteTunesById(db, tuneIds, options)
    return tuneIds.length
  })
}

export async function addTunesToList(
  db: CrosstuneDb,
  listId: string,
  userTuneIds: readonly string[],
): Promise<{ undo: Undo; added: number }> {
  const created: string[] = []
  await writeTx(db, async () => {
    const list = await db.lists.get(listId)
    if (!list || list.deleted_at) throw new RowGoneError(LIST_NOT_FOUND)
    const items = await activeItems(db, listId)
    const members = new Set(items.map((item) => item.user_tune_id))
    let position = nextPosition(items)
    const at = now()
    const toAdd = unique(userTuneIds).filter((userTuneId) => !members.has(userTuneId))
    await liveRows(db.user_tunes, toAdd, TUNE_NOT_FOUND)
    for (const userTuneId of toAdd) {
      const id = newId()
      await putRow(db, 'list_items', {
        id,
        created_at: at,
        updated_at: at,
        deleted_at: null,
        server_seq: 0,
        list_id: listId,
        user_tune_id: userTuneId,
        position,
      })
      position += 1
      created.push(id)
    }
  })
  return {
    added: created.length,
    undo: async () => {
      if (created.length === 0) return
      await writeTx(db, async () => {
        const at = now()
        for (const id of created) await deleteCascading(db, 'list_items', id, at)
      })
    },
  }
}

export async function createListWithTunes(
  db: CrosstuneDb,
  name: string,
  userTuneIds: readonly string[],
): Promise<{ undo: Undo; listId: string }> {
  const listId = await writeTx(db, async () => {
    const id = await createList(db, name)
    await addTunesToList(db, id, userTuneIds)
    return id
  })
  return { undo: () => deleteList(db, listId), listId }
}

export async function removeTunesFromList(
  db: CrosstuneDb,
  itemIds: readonly string[],
): Promise<Undo> {
  const ids = unique(itemIds)
  const copies = await writeTx(db, async () => {
    const at = now()
    await liveRows(db.list_items, ids, TUNE_NOT_IN_LIST)
    const known = await itemIdsOfSameTunes(db, ids)
    for (const id of ids) await deleteCascading(db, 'list_items', id, at)
    return known
  })
  return () => restoreListItems(db, ids, copies)
}
