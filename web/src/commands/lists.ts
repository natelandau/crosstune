import type { CrosstuneDb } from '../db/schema'
import type { LocalListItem } from '../db/types'
import { moveBeside } from '../domain/order'
import { LIST_NAME_REQUIRED, LIST_NOT_FOUND, RowGoneError } from './messages'
import { deleteCascading } from './cascade'
import { activeByPosition, newId, nextPosition, now, putRow, recordingTx, writeTx } from './write'

export async function activeItems(db: CrosstuneDb, listId: string): Promise<LocalListItem[]> {
  return activeByPosition(await db.list_items.where('list_id').equals(listId).toArray())
}

export async function createList(db: CrosstuneDb, name: string): Promise<string> {
  const trimmed = name.trim()
  if (!trimmed) throw new Error(LIST_NAME_REQUIRED)
  const at = now()
  const id = newId()
  await writeTx(db, async () => {
    const lists = await db.lists.toArray()
    const position = nextPosition(lists.filter((list) => !list.deleted_at))
    await putRow(db, 'lists', {
      id,
      created_at: at,
      updated_at: at,
      deleted_at: null,
      server_seq: 0,
      name: trimmed,
      position,
    })
  })
  return id
}

export async function renameList(db: CrosstuneDb, listId: string, name: string): Promise<void> {
  const trimmed = name.trim()
  if (!trimmed) throw new Error(LIST_NAME_REQUIRED)
  await writeTx(db, async () => {
    const list = await db.lists.get(listId)
    if (!list || list.deleted_at) throw new RowGoneError(LIST_NOT_FOUND)
    await putRow(db, 'lists', { ...list, name: trimmed, updated_at: now() })
  })
}

export async function deleteList(db: CrosstuneDb, listId: string): Promise<void> {
  const at = now()
  await recordingTx(db, async () => {
    await deleteCascading(db, 'lists', listId, at)
  })
}

export async function addToList(
  db: CrosstuneDb,
  listId: string,
  userTuneId: string,
): Promise<string> {
  const at = now()
  return writeTx(db, async () => {
    const items = await activeItems(db, listId)
    const existing = items.find((item) => item.user_tune_id === userTuneId)
    return existing ? existing.id : appendItem(db, listId, userTuneId, items, at)
  })
}

/** Puts a new item for the tune past the list's other items. Runs inside a write. */
async function appendItem(
  db: CrosstuneDb,
  listId: string,
  userTuneId: string,
  items: LocalListItem[],
  at: string,
): Promise<string> {
  const list = await db.lists.get(listId)
  if (!list || list.deleted_at) throw new RowGoneError(LIST_NOT_FOUND)
  const id = newId()
  await putRow(db, 'list_items', {
    id,
    created_at: at,
    updated_at: at,
    deleted_at: null,
    server_seq: 0,
    list_id: listId,
    user_tune_id: userTuneId,
    position: nextPosition(items),
  })
  return id
}

/** Takes the item out of its list, returning what puts it back. */
export async function removeFromList(
  db: CrosstuneDb,
  itemId: string,
): Promise<() => Promise<void>> {
  const at = now()
  const copies = await writeTx(db, async () => {
    const known = await itemIdsOfSameTunes(db, [itemId])
    await deleteCascading(db, 'list_items', itemId, at)
    return known
  })
  return () => restoreListItems(db, [itemId], copies)
}

/**
 * Puts a tune in a list or takes it out, by its user tune id. True when that changed the list;
 * false when the tune was already where it was asked to be.
 */
export async function setTuneInList(
  db: CrosstuneDb,
  listId: string,
  userTuneId: string,
  inList: boolean,
): Promise<boolean> {
  const at = now()
  return writeTx(db, async () => {
    const items = await activeItems(db, listId)
    const item = items.find((candidate) => candidate.user_tune_id === userTuneId)
    if (inList === (item !== undefined)) return false
    if (item) await deleteCascading(db, 'list_items', item.id, at)
    else await appendItem(db, listId, userTuneId, items, at)
    return true
  })
}

/**
 * The ids of every item, deleted ones included, that holds the tune of one of `itemIds`. Read
 * before a removal, so its undo can tell a copy the list already had from one added since.
 */
export async function itemIdsOfSameTunes(
  db: CrosstuneDb,
  itemIds: readonly string[],
): Promise<ReadonlySet<string>> {
  const items = await db.list_items.bulkGet([...itemIds])
  const userTuneIds = new Set(items.flatMap((item) => item?.user_tune_id ?? []))
  const copies = await db.list_items
    .where('user_tune_id')
    .anyOf([...userTuneIds])
    .primaryKeys()
  return new Set(copies)
}

/**
 * Puts removed items back in their lists, each at the place it held. An item whose list or
 * tune has since gone stays out, and so does one whose tune was added to the list again since,
 * by an item that is not in `known`, from `itemIdsOfSameTunes`.
 */
export async function restoreListItems(
  db: CrosstuneDb,
  itemIds: readonly string[],
  known: ReadonlySet<string>,
): Promise<void> {
  if (itemIds.length === 0) return
  await writeTx(db, async () => {
    const at = now()
    const removed = (await db.list_items.bulkGet([...itemIds])).filter(
      (item): item is LocalListItem => !!item?.deleted_at,
    )
    const liveIds = (rows: ({ id: string; deleted_at: string | null } | undefined)[]) =>
      new Set(rows.flatMap((row) => (row && !row.deleted_at ? [row.id] : [])))
    const listIds = new Set(removed.map((item) => item.list_id))
    const userTuneIds = new Set(removed.map((item) => item.user_tune_id))
    const liveLists = liveIds(await db.lists.bulkGet([...listIds]))
    const liveTunes = liveIds(await db.user_tunes.bulkGet([...userTuneIds]))
    const restorable = removed.filter(
      (item) => liveLists.has(item.list_id) && liveTunes.has(item.user_tune_id),
    )
    const byList = new Map<string, LocalListItem[]>()
    for (const item of restorable) {
      const items = byList.get(item.list_id) ?? []
      items.push(item)
      byList.set(item.list_id, items)
    }
    for (const [listId, items] of byList) {
      const active = await activeItems(db, listId)
      const addedSince = new Set(
        active.flatMap((member) => (known.has(member.id) ? [] : [member.user_tune_id])),
      )
      const toRestore = items.filter((item) => !addedSince.has(item.user_tune_id))
      if (toRestore.length === 0) continue
      const restored = toRestore.map((item) => ({ ...item, deleted_at: null, updated_at: at }))
      const restoredIds = new Set(restored.map((item) => item.id))
      for (const item of restored) await putRow(db, 'list_items', item)
      // The freed position may already be reused by another item, so restored
      // rows compete for their old slot: a restored item held it first.
      const merged = [...active, ...restored].sort((a, b) => {
        if (a.position !== b.position) return a.position - b.position
        return Number(restoredIds.has(b.id)) - Number(restoredIds.has(a.id))
      })
      await writeOrder(db, merged)
    }
  })
}

/** Renumber from 0, touching only the rows whose position changed. */
async function writeOrder(db: CrosstuneDb, ordered: LocalListItem[]): Promise<void> {
  const at = now()
  for (const [position, item] of ordered.entries()) {
    if (item.position !== position) {
      await putRow(db, 'list_items', { ...item, position, updated_at: at })
    }
  }
}

/** Move an item just past the target; see moveBeside. */
export async function moveItem(
  db: CrosstuneDb,
  listId: string,
  itemId: string,
  targetItemId: string,
): Promise<void> {
  await writeTx(db, async () => {
    const items = await activeItems(db, listId)
    await writeOrder(
      db,
      moveBeside(items, (item) => item.id, itemId, targetItemId),
    )
  })
}
