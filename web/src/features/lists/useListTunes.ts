import { useCallback, useMemo } from 'react'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { activeItems, moveItem } from '../../commands/lists'
import { useDb } from '../../db/DbProvider'
import type { MenuItem } from '../../ui/menuTypes'
import { movedAnnouncement } from '../../ui/reorderCopy'
import { useLatest } from '../../ui/useLatest'
import { useTunesWithScans } from '../scans/useScans'
import { moveMenuItems } from '../../ui/moveMenu'
import type { ListItemView } from './useLists'
import { listShows } from './useListShowArchived'
import { useReplayedOrder } from './useReplayedOrder'

const itemIdOf = (view: ListItemView) => view.item.id

export interface ListTunes {
  /** The rows on screen: stored order with every move in flight replayed, archived ones dropped. */
  visible: ListItemView[]
  /** Send the visible row at `fromIndex` to `toIndex`, showing it there at once and writing it behind. */
  move: (fromIndex: number, toIndex: number) => void
  /** The moves that apply to `entry`, the visible row at `index`. The same function while the
   * number of rows holds. */
  moveItems: (entry: ListItemView, index: number) => MenuItem[]
  /** What the last move said it did, for a status line. */
  announcement: string
  /** Tunes with live scans, for the row's Scans action. */
  tunesWithScans: ReadonlySet<string>
}

/**
 * A list's tunes in their stored order with moves shown before the store holds them.
 * `items` must be the array the query returned, not one built again each render: a fresh
 * array every render reads as a fresh read, which would drop a move before the screen has
 * caught up and flash the order it had before.
 */
export function useListTunes({
  listId,
  items,
  showArchived,
  onMoveStart,
  onError,
}: {
  listId: string
  items: readonly ListItemView[]
  /** Whether archived tunes show; hidden ones keep their place when others move. */
  showArchived: boolean
  /** A move has begun, so an error line can drop what an earlier one left on it. */
  onMoveStart?: () => void
  onError: (message: string) => void
}): ListTunes {
  const db = useDb()
  const analytics = useAnalytics()
  const tunesWithScans = useTunesWithScans()
  const { ordered, move, announcement } = useReplayedOrder({
    items,
    idOf: itemIdOf,
    write: (itemId, targetId) => moveItem(db, listId, itemId, targetId),
    readOrder: async () => (await activeItems(db, listId)).map((item) => item.id),
    announce: (rows, from, to) => movedAnnouncement(rows[from]!.tune.title, to + 1, rows.length),
    onMoveStart,
    onMoved: () => analytics.send('list_reordered', { list_id: listId }),
    onError,
  })
  const visible = useMemo(
    () => ordered.filter((view) => listShows(view, showArchived)),
    [ordered, showArchived],
  )
  // The rows a menu item acts on are the ones on screen when it is pressed, not when it opened.
  const onScreenRef = useLatest(visible)

  const moveRef = useLatest(move)

  const count = visible.length
  const moveItems = useCallback(
    (entry: ListItemView, index: number) =>
      moveMenuItems(index, count, (place) => () => {
        const rows = onScreenRef.current
        const at = rows.findIndex((row) => row.item.id === entry.item.id)
        if (at >= 0) moveRef.current(rows, at, place(at, rows.length - 1))
      }),
    [count, onScreenRef, moveRef],
  )

  return {
    visible,
    move: (fromIndex, toIndex) => move(visible, fromIndex, toIndex),
    moveItems,
    announcement,
    tunesWithScans,
  }
}
