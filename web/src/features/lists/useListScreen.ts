import { useMemo, useState } from 'react'
import { addToList } from '../../commands/lists'
import { useDb } from '../../db/DbProvider'
import type { LocalList } from '../../db/types'
import { useItemPresence } from '../../sync/useItemPresence'
import { DELETE } from '../../ui/confirmCopy'
import type { ConfirmAnswer, ConfirmQuestion } from '../../ui/confirmQuestion'
import type { MenuItem } from '../../ui/menuTypes'
import { messageFor } from '../../ui/useAction'
import { useDeleteAndLeave } from '../../ui/useDeleteAndLeave'
import { SHOW_ARCHIVED } from '../catalog/catalogCopy'
import { useInstruments } from '../settings/useInstruments'
import { DELETE_LIST_MESSAGE } from './deleteListMessage'
import { SELECT } from '../selection/selectionCopy'
import { DELETE_LIST, HIDE_ARCHIVED, RENAME } from './listsCopy'
import type { ListNameTarget } from './useListName'
import { listShows, useListShowArchived } from './useListShowArchived'
import { useListActions } from './useListActions'
import { useRemoveFromList } from './useRemoveFromList'
import { readListView, useListView, type ListItemView } from './useLists'

export interface ListScreen {
  /** The list and the settings its screen needs have been read. */
  ready: boolean
  notFound: boolean
  /** Null until read, once deleted, and when the list is gone. */
  list: LocalList | null
  items: ListItemView[] | undefined
  /** The list's name while its confirmed delete runs, so "gone" is not mistaken for a remote delete. */
  deletingName: string | null
  /** The list and every setting its menu words have been read. */
  settingsRead: boolean
  visibleCount: number
  showArchived: boolean | undefined
  setShowArchived: (show: boolean) => Promise<void>
  instruments: ReturnType<typeof useInstruments>
  /** The one error line: every action on this screen and every move report onto it. */
  error: string | null
  setError: (message: string | null) => void
  /** The user tune ids already in the list. */
  taken: Set<string>
  /** Takes the item out of the list and offers Undo in a toast. */
  remove: (item: ListItemView) => Promise<void>
  add: (userTuneId: string) => Promise<void>
  removeList: () => void
  picking: boolean
  setPicking: (picking: boolean) => void
  naming: ListNameTarget | null
  setNaming: (target: ListNameTarget | null) => void
  /** The list's own actions; Select is offered only when `onSelect` is given. */
  menuItems: (options: { onSelect?: () => void }) => MenuItem[]
  /** Why there are no rows to show, null while there are some. */
  emptyKind: 'empty' | 'allArchived' | null
}

/** One list's data, its settings, and the actions its screen offers. */
export function useListScreen(
  listId: string,
  {
    confirm,
    leave,
  }: {
    confirm: (question: ConfirmQuestion) => Promise<ConfirmAnswer>
    leave: () => void
  },
): ListScreen {
  const view = useListView(listId)
  const [showArchived, setShowArchived] = useListShowArchived()
  const instruments = useInstruments()
  const db = useDb()
  const actions = useListActions()
  const [error, setError] = useState<string | null>(null)
  const [picking, setPicking] = useState(false)
  const [naming, setNaming] = useState<ListNameTarget | null>(null)
  const { deletingName, start: startDelete } = useDeleteAndLeave({
    confirm,
    remove: () => actions.remove(listId),
    leave,
    onStart: () => setError(null),
    onError: setError,
    subject: listId,
  })
  const removeFromList = useRemoveFromList({ onError: setError })

  const deleted = deletingName !== null
  const settingsRead = showArchived !== undefined && instruments !== undefined
  const ready = view !== undefined && settingsRead
  const list = view && !deleted ? view.list : null
  const presence = useItemPresence(
    !ready || deleted ? undefined : view !== null,
    async () => (await readListView(db, listId)) !== null,
  )
  const notFound = presence === 'gone'
  const items = view?.items
  const visibleCount = items ? items.filter((item) => listShows(item, !!showArchived)).length : 0
  const taken = useMemo(() => new Set(items ? items.map((item) => item.userTune.id) : []), [items])

  const remove = (item: ListItemView) => removeFromList(listId, item.item.id, list?.name)

  const removeList = () => {
    if (!list) return
    void startDelete(list.name, {
      title: `Delete "${list.name}"?`,
      message: DELETE_LIST_MESSAGE,
      action: DELETE,
    })
  }

  const add = async (userTuneId: string) => {
    if (!list) return
    setError(null)
    try {
      await addToList(db, list.id, userTuneId)
    } catch (caught) {
      setError(messageFor(caught))
    }
  }

  const menuItems = ({ onSelect }: { onSelect?: () => void }): MenuItem[] => {
    if (!list) return []
    return [
      ...(onSelect ? [{ label: SELECT, onPress: onSelect }] : []),
      {
        label: RENAME,
        onPress: () => setNaming({ kind: 'rename', listId: list.id, name: list.name }),
      },
      showArchived
        ? { label: HIDE_ARCHIVED, onPress: () => void setShowArchived(false) }
        : { label: SHOW_ARCHIVED, onPress: () => void setShowArchived(true) },
      { label: DELETE_LIST, tone: 'error', onPress: removeList },
    ]
  }

  const emptyKind = !items
    ? null
    : items.length === 0
      ? 'empty'
      : visibleCount === 0
        ? 'allArchived'
        : null

  return {
    ready,
    notFound,
    list,
    items,
    deletingName,
    settingsRead,
    visibleCount,
    showArchived,
    setShowArchived,
    instruments,
    error,
    setError,
    taken,
    remove,
    add,
    removeList,
    picking,
    setPicking,
    naming,
    setNaming,
    menuItems,
    emptyKind,
  }
}
