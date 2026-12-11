import { ListX } from 'lucide-react'
import { createElement, useContext, useEffect, useRef, useState } from 'react'
import { moveItem } from '../../commands/lists'
import { useDb } from '../../db/DbProvider'
import { ErrorLine } from '../../ui/ErrorLine'
import { HeadingLevelContext } from '../../ui/headingLevel'
import { moveMenuItems } from '../../ui/moveMenu'
import { useReorderAnnouncer } from '../../ui/reorder'
import { movedAnnouncement } from '../../ui/reorderCopy'
import { Row, type RowAction } from '../../ui/Row'
import { RowList } from '../../ui/RowList'
import { moveActions } from '../../ui/sharedActions'
import { messageFor } from '../../ui/useAction'
import { useLatest } from '../../ui/useLatest'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { useRemoveFromList } from '../lists/useRemoveFromList'
import { NOT_PLAYABLE, REMOVE } from '../lists/listsCopy'
import { readListView } from '../lists/useLists'
import { useReplayedOrder } from '../lists/useReplayedOrder'
import { NOW_PLAYING, REMOVE_FROM_LIST, UP_NEXT } from './fullPlayerCopy'
import type { QueueKey } from './playQueue'
import { usePlaybackQueue, type ActiveQueue } from './usePlaybackQueue'

/** A heading at the level of the surface Up Next sits in, such as a sheet's. */
function SectionHeading({ text }: { text: string }) {
  const level = useContext(HeadingLevelContext)
  return createElement(`h${level}`, { className: 't-heading px-4 pt-4 pb-2' }, text)
}

/**
 * What plays now and what plays after it, from the running queue: the phone's full player
 * shows it in place of the track, and a wide screen's Now Playing panel under the track. A tap
 * on an item plays it. A list with shuffle off is edited here: a drag or the row's moves
 * reorder the list itself, and Remove from List takes a tune out. A shuffled list and a tune's
 * sources are read-only, since the list or the tune page owns their order.
 */
export function UpNext({ queue }: { queue: ActiveQueue }) {
  const db = useDb()
  const analytics = useAnalytics()
  const { jump } = usePlaybackQueue()
  const { source } = queue
  const { announce, region } = useReorderAnnouncer()
  const [error, setError] = useState<string | null>(null)
  const removeFromList = useRemoveFromList({ source: 'player', onError: setError })
  const listId = source.kind === 'list' ? source.listId : null
  const editable = listId !== null && !queue.shuffled

  const titleOf = (key: QueueKey) => queue.titles?.get(key) ?? ''
  const listItemOf = (key: QueueKey): { listId: string; itemId: string } => {
    const itemId = queue.listItems.get(key)
    if (listId === null || itemId === undefined) {
      throw new Error(`Up Next found no list item for tune ${key} in the playing list`)
    }
    return { listId, itemId }
  }

  const { ordered, move, announcement } = useReplayedOrder({
    items: queue.upcoming,
    idOf: (key) => key,
    write: (key, targetKey) => {
      const moved = listItemOf(key)
      return moveItem(db, moved.listId, moved.itemId, listItemOf(targetKey).itemId)
    },
    readOrder: async () =>
      listId === null
        ? []
        : ((await readListView(db, listId))?.items.map((view) => view.tune.id) ?? []),
    announce: (rows, from, to) => movedAnnouncement(titleOf(rows[from]!), to + 1, rows.length),
    onMoveStart: () => setError(null),
    onMoved: () => {
      if (listId !== null) analytics.send('list_reordered', { list_id: listId, source: 'player' })
    },
    onError: setError,
  })
  // Only items whose names have been read: a row never shows, or is named, empty.
  const shown = ordered.filter((key) => queue.titles?.has(key))
  // The rows a move acts on are the ones on screen when it is pressed, not when its menu opened.
  const onScreenRef = useLatest(shown)

  const nowPlayingRef = useRef<HTMLDivElement>(null)
  const current = queue.key

  useEffect(() => {
    if (announcement) announce(announcement)
  }, [announcement, announce])

  const remove = (key: QueueKey) => {
    try {
      const { listId: fromList, itemId } = listItemOf(key)
      void removeFromList(fromList, itemId, queue.name)
    } catch (caught) {
      setError(messageFor(caught))
    }
  }

  const actionsFor = (
    key: QueueKey,
    index: number,
  ): { actions: RowAction[]; menu: RowAction[] } => {
    if (!editable) return { actions: [], menu: [] }
    const removeAction: RowAction = {
      id: 'remove',
      label: REMOVE_FROM_LIST,
      shortLabel: REMOVE,
      icon: ListX,
      tone: 'danger',
      onAction: () => remove(key),
    }
    const moves = moveMenuItems(index, shown.length, (place) => () => {
      const rows = onScreenRef.current
      const at = rows.indexOf(key)
      if (at >= 0) move(rows, at, place(at, rows.length - 1))
    })
    return { actions: [removeAction], menu: [...moveActions(moves), removeAction] }
  }

  return (
    <div data-up-next className="flex flex-col">
      <SectionHeading text={NOW_PLAYING} />
      <div ref={nowPlayingRef} className="contents">
        <RowList label={NOW_PLAYING}>
          {current !== null && queue.titles?.has(current) && (
            // One id whatever plays, so the row, and focus on it, outlast a change of item.
            <Row id="now-playing" textValue={titleOf(current)} title={titleOf(current)} playing />
          )}
        </RowList>
      </div>
      <ErrorLine error={error} place="bar" />
      {/* With nothing after the current item, only Now Playing shows. */}
      {shown.length > 0 && <SectionHeading text={UP_NEXT} />}
      {shown.length > 0 && (
        <RowList
          // Mounted again as it turns read-only, since a list that once reordered keeps its
          // move buttons.
          key={editable ? 'editable' : 'read-only'}
          label={UP_NEXT}
          onAction={(key) => {
            // An item that will not play is passed over, so a tap on it would play a later one.
            if (queue.passedOver.has(String(key))) return
            // The tapped row leaves the list as it plays, so focus goes ahead of it.
            nowPlayingRef.current?.querySelector<HTMLElement>('[role="row"]')?.focus()
            jump(String(key))
          }}
          onReorder={
            editable
              ? (key, toIndex) => {
                  const from = shown.indexOf(String(key))
                  if (from >= 0) move(shown, from, toIndex)
                }
              : undefined
          }
        >
          {shown.map((key, index) => {
            const title = titleOf(key)
            const passedOver = queue.passedOver.has(key)
            return (
              <Row
                key={key}
                id={key}
                textValue={passedOver ? `${title}, ${NOT_PLAYABLE}` : title}
                title={title}
                detail={passedOver ? NOT_PLAYABLE : undefined}
                // On its own line, so the reason stays in view however narrow the panel is.
                stacked={passedOver}
                dimmed={passedOver}
                {...actionsFor(key, index)}
              />
            )
          })}
        </RowList>
      )}
      {region}
    </div>
  )
}
