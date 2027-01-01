import { Ellipsis, ListPlus, SquarePen, Tag } from 'lucide-react'
import { useEffect, useMemo, useState } from 'react'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { countBucket } from '../../usage/buckets'
import { bulkPatchFields } from '../../usage/tuneFields'
import { STATUSES } from '../../api/vocabulary'
import {
  deleteTunes,
  removeTunesFromList,
  setArchivedMany,
  updateTunes,
  type BulkPatch,
  type Undo,
} from '../../commands/bulk'
import { STATUS_LABELS } from '../../constants'
import { useDb } from '../../db/DbProvider'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import type { ConfirmAnswer, ConfirmQuestion } from '../../ui/confirmQuestion'
import type { MenuItem } from '../../ui/menuTypes'
import type { ToastUndo } from '../../ui/Toast'
import { useAction, type Action } from '../../ui/useAction'
import { ADD_TO_LIST } from '../lists/listPickerCopy'
import type { ListAddition } from '../lists/useListPicker'
import { deleteTunesQuestion } from '../tune/deleteTuneQuestion'
import {
  addedToListToast,
  archivedToast,
  archiveLabel,
  createdListToast,
  deleteTunesLabel,
  EDIT_SELECTED,
  editedToast,
  MORE_CAPTION,
  removedFromListToast,
  removeFromListLabel,
  SET_STATUS,
  setStatusLabel,
} from './selectionCopy'
import { MORE_BUTTON_ID, type SelectionButton } from './selectionButton'
import { useActiveSignal } from './useActiveSignal'
import type { CatalogEntry } from '../../db/types'

/** Where the selection is being made, since a list offers one action the catalog cannot. */
export type SelectionContext =
  | { kind: 'catalog' }
  | {
      kind: 'list'
      listId: string
      listName: string
      /** The selected rows' `list_items`, which are what a removal tombstones. */
      itemIds: readonly string[]
    }

export type BulkSheet = 'edit' | 'list' | null

export interface BulkActionsOptions {
  /** Whether the selection mode is on; leaving it closes an open sheet or question. */
  active: boolean
  /** The selected rows' tunes, in screen order. A tune that is in a list twice can come twice. */
  entries: readonly CatalogEntry[]
  context: SelectionContext
  onExit: () => void
  confirm: (question: ConfirmQuestion) => Promise<ConfirmAnswer>
  toast: (message: string, undo?: ToastUndo) => void
}

export interface BulkActionsState {
  /** The selected tunes, each once, in screen order. */
  entries: readonly CatalogEntry[]
  /** The selected tunes' user tune ids, in screen order, for the list picker. */
  ids: readonly string[]
  /** The selection bar's buttons: Set status, Edit, Add to list, then More. */
  buttons: SelectionButton[]
  /** One item per status, for the Set status menu. */
  statusItems: MenuItem[]
  /** Archive, Unarchive, Remove from list on a list, and Delete last. */
  more: MenuItem[]
  /** A failed status or More write, for the screen to show beside its toolbar. */
  error: string | null
  sheet: BulkSheet
  /** Opening the edit sheet drops the last edit's failure. */
  setSheet: (sheet: BulkSheet) => void
  /** Closes `which` if it is still the sheet open, so a late dismissal cannot close the next. */
  closeSheet: (which: Exclude<BulkSheet, null>) => void
  /** The edit sheet's write. A failure stays in the sheet, which holds the musician's work. */
  edit: { error: string | null; pending: boolean; apply: (patch: BulkPatch) => Promise<void> }
  /** The list picker added the tunes; it ran its own write, so this only reports it. */
  listAdded: (addition: ListAddition) => void
}

/**
 * The one place a bulk action is defined: what it is called, what it writes, what its toast
 * says, and how it is undone. A write applies to the whole selection at once and ends the
 * mode, while a failure keeps both the mode and the selection so it can be tried again.
 * Delete alone asks first and raises no toast, because it can take recordings with it that no
 * undo can bring back. The caller supplies the confirmation and the toast.
 */
export function useBulkActionsWith({
  active,
  entries: rowEntries,
  context,
  onExit,
  confirm,
  toast,
}: BulkActionsOptions): BulkActionsState {
  const db = useDb()
  const analytics = useAnalytics()
  // Two actions, because a failed edit belongs in the sheet still holding the musician's
  // work while every other failure belongs on the screen behind it.
  const bar = useAction()
  const edit = useAction()
  const questionSignal = useActiveSignal(active)
  const [sheet, setOpenSheet] = useState<BulkSheet>(null)
  if (!active && sheet !== null) setOpenSheet(null)

  const { clear: clearBar } = bar
  useEffect(() => {
    if (!active) clearBar()
  }, [active, clearBar])

  const entries = useMemo(
    () => [...new Map(rowEntries.map((entry) => [entry.userTune.id, entry])).values()],
    [rowEntries],
  )
  const ids = useMemo(() => entries.map((entry) => entry.userTune.id), [entries])

  const apply = (
    action: Action,
    work: () => Promise<{ undo: Undo; message: string }>,
    onDone: () => void,
  ) => {
    return action.attempt(async () => {
      const { undo, message } = await work()
      toast(message, undo)
    }, onDone)
  }

  const statusItems: MenuItem[] = STATUSES.map((status) => ({
    label: STATUS_LABELS[status],
    onPress: () =>
      void apply(
        bar,
        async () => {
          const undo = await updateTunes(db, ids, { userTune: { status } })
          analytics.send('bulk_edit_applied', {
            count_bucket: countBucket(ids.length),
            action: 'status',
            fields_changed: ['status'],
          })
          return { undo, message: setStatusLabel(ids.length, status) }
        },
        onExit,
      ),
  }))

  // Only the tunes in the opposite state, so the count names what the item will actually change.
  const archiveItem = (archive: boolean): MenuItem | null => {
    const targets = entries.filter((entry) => (entry.userTune.archived_at === null) === archive)
    if (targets.length === 0) return null
    return {
      label: archiveLabel(targets.length, archive),
      tone: 'warning',
      onPress: () =>
        void apply(
          bar,
          async () => {
            const undo = await setArchivedMany(
              db,
              targets.map((entry) => entry.userTune.id),
              archive,
            )
            analytics.send('bulk_edit_applied', {
              count_bucket: countBucket(targets.length),
              action: 'archive',
              archived: archive,
            })
            return { undo, message: archivedToast(targets.length, archive) }
          },
          onExit,
        ),
    }
  }

  const confirmDelete = async () => {
    const signal = questionSignal()
    const question = await deleteTunesQuestion(db, entries)
    const { confirmed, optionChosen } = await confirm({ ...question, signal })
    if (!confirmed) return
    // No toast: this is the one bulk action with nothing to undo.
    void bar.attempt(async () => {
      await deleteTunes(db, ids, { deleteRecordings: optionChosen })
      analytics.send('bulk_edit_applied', {
        count_bucket: countBucket(ids.length),
        action: 'delete',
      })
    }, onExit)
  }

  const more: MenuItem[] = [archiveItem(true), archiveItem(false)].filter(
    (item): item is MenuItem => item !== null,
  )
  if (context.kind === 'list' && context.itemIds.length > 0) {
    const { listId, listName, itemIds } = context
    more.push({
      label: removeFromListLabel(ids.length),
      tone: 'error',
      onPress: () =>
        void apply(
          bar,
          async () => {
            const undo = await removeTunesFromList(db, itemIds)
            analytics.send('tunes_removed_from_list', {
              list_id: listId,
              count_bucket: countBucket(ids.length),
            })
            return { undo, message: removedFromListToast(ids.length, listName) }
          },
          onExit,
        ),
    })
  }

  // Absent at zero selected, where a More menu can still open, so it never offers to delete
  // nothing; pending keeps a second press off a write already running.
  if (entries.length > 0 && !bar.pending) {
    more.push({
      label: deleteTunesLabel(entries.length),
      tone: 'error',
      onPress: () => void confirmDelete(),
    })
  }

  const setSheet = (next: BulkSheet) => {
    if (next === 'edit') edit.clear()
    setOpenSheet(next)
  }
  const closeSheet = (which: Exclude<BulkSheet, null>) =>
    setOpenSheet((current) => (current === which ? null : current))

  const buttons: SelectionButton[] = [
    { id: 'status', label: SET_STATUS, icon: Tag, menu: statusItems },
    { id: 'edit', label: EDIT_SELECTED, icon: SquarePen, onPress: () => setSheet('edit') },
    { id: 'list', label: ADD_TO_LIST, icon: ListPlus, onPress: () => setSheet('list') },
    { id: MORE_BUTTON_ID, label: MORE_ACTIONS, caption: MORE_CAPTION, icon: Ellipsis, menu: more },
  ]

  return {
    entries,
    ids,
    buttons,
    statusItems,
    more,
    error: bar.error,
    sheet,
    setSheet,
    closeSheet,
    edit: {
      error: edit.error,
      pending: edit.pending,
      apply: (patch: BulkPatch) =>
        apply(
          edit,
          async () => {
            const undo = await updateTunes(db, ids, patch)
            analytics.send('bulk_edit_applied', {
              count_bucket: countBucket(ids.length),
              action: 'edit',
              fields_changed: bulkPatchFields(patch),
            })
            return { undo, message: editedToast(ids.length) }
          },
          () => {
            setOpenSheet(null)
            onExit()
          },
        ),
    },
    listAdded: ({ undo, added, listName, created }: ListAddition) => {
      toast(created ? createdListToast(added, listName) : addedToListToast(added, listName), undo)
      setOpenSheet(null)
      onExit()
    },
  }
}
