import { useLiveQuery } from 'dexie-react-hooks'
import { activeItems } from '../../commands/lists'
import { activeByPosition } from '../../commands/write'
import { useDb } from '../../db/DbProvider'
import { createSharedLiveQuery } from '../../db/sharedLiveQuery'
import type { CrosstuneDb } from '../../db/schema'
import { liveTune } from '../../db/tunes'
import type { LocalList, LocalListItem, LocalTune, LocalUserTune } from '../../db/types'

export type ListSummary = LocalList & { count: number; lastEditedAt: string }

/** The newest updated_at across a list and its item rows; removed items count, since removing a tune edits the list. */
function lastEdited(list: LocalList, items: LocalListItem[]): string {
  return items.reduce(
    (latest, item) => (Date.parse(item.updated_at) > Date.parse(latest) ? item.updated_at : latest),
    list.updated_at,
  )
}

/**
 * The live lists in position order, kept live. Reach for it over `useLists` unless the screen
 * shows item counts or edit times: it never reads `list_items`, so adding or removing a tune
 * does not re-run it. The sidebar and the tune page read it at once, so they share one query.
 */
export const useActiveLists = createSharedLiveQuery(async (db): Promise<LocalList[]> =>
  activeByPosition(await db.lists.toArray()),
)

/** The live lists with each one's item count and last edit, for the lists screen. */
export function useLists(): ListSummary[] | undefined {
  const db = useDb()
  return useLiveQuery(async () => {
    const [rows, allItems] = await Promise.all([db.lists.toArray(), db.list_items.toArray()])
    const lists = activeByPosition(rows)
    const itemsByList = new Map<string, LocalListItem[]>()
    for (const item of allItems) {
      const own = itemsByList.get(item.list_id)
      if (own) own.push(item)
      else itemsByList.set(item.list_id, [item])
    }
    return lists.map((list) => {
      const own = itemsByList.get(list.id) ?? []
      return {
        ...list,
        count: own.filter((i) => !i.deleted_at).length,
        lastEditedAt: lastEdited(list, own),
      }
    })
  }, [db])
}

export interface ListItemView {
  item: LocalListItem
  tune: LocalTune
  userTune: LocalUserTune
}

/** A list and its live tunes in stored order, or null when the list is gone. */
export async function readListView(
  db: CrosstuneDb,
  listId: string,
): Promise<{ list: LocalList; items: ListItemView[] } | null> {
  const list = await db.lists.get(listId)
  if (!list || list.deleted_at) return null
  const items = await activeItems(db, listId)
  const userTunes = await db.user_tunes.bulkGet(items.map((item) => item.user_tune_id))
  const tunes = await db.tunes.bulkGet(userTunes.map((userTune) => userTune?.tune_id ?? ''))
  const views: ListItemView[] = []
  for (const [index, item] of items.entries()) {
    const userTune = userTunes[index]
    const tune = tunes[index]
    const liveTuneRow = liveTune(tune)
    if (userTune && !userTune.deleted_at && liveTuneRow) {
      views.push({ item, tune: liveTuneRow, userTune })
    }
  }
  return { list, items: views }
}

export function useListView(
  listId: string,
): { list: LocalList; items: ListItemView[] } | null | undefined {
  const db = useDb()
  return useLiveQuery(() => readListView(db, listId), [db, listId])
}

/** The tune's live list item per list it is in, keyed by list id, so removal has the item to tombstone. */
export function useMembership(userTuneId: string): Map<string, string> {
  const db = useDb()
  return (
    useLiveQuery(async () => {
      const items = await db.list_items.where('user_tune_id').equals(userTuneId).toArray()
      return new Map(items.filter((i) => !i.deleted_at).map((i) => [i.list_id, i.id]))
    }, [db, userTuneId]) ?? new Map<string, string>()
  )
}

/**
 * How many of the given tunes each list holds, keyed by list id. Undefined until the first
 * result arrives, so a caller can tell "still loading" apart from "loaded, none of these in
 * it". Depends on the ids joined into one string rather than the array itself, since a caller
 * that rebuilds the array every render would otherwise resubscribe the query on every render;
 * pass a memoized array anyway so the caller's own re-renders stay cheap.
 */
export function useMembershipCounts(
  userTuneIds: readonly string[],
): Map<string, number> | undefined {
  const db = useDb()
  const key = userTuneIds.join(',')
  return useLiveQuery(async () => {
    if (userTuneIds.length === 0) return new Map<string, number>()
    const items = await db.list_items
      .where('user_tune_id')
      .anyOf([...userTuneIds])
      .toArray()
    // By tune, not by item: a tune can be in a list twice.
    const held = new Map<string, Set<string>>()
    for (const item of items) {
      if (item.deleted_at) continue
      const tunes = held.get(item.list_id) ?? new Set()
      held.set(item.list_id, tunes.add(item.user_tune_id))
    }
    return new Map([...held].map(([listId, tunes]) => [listId, tunes.size]))
  }, [db, key])
}
