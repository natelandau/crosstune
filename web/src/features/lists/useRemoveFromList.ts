import { useRef } from 'react'
import { useToast } from '../../ui/Toast'
import { messageFor } from '../../ui/useAction'
import type { Source } from '../../usage/events'
import { removedFromListToast } from '../selection/selectionCopy'
import { useListActions } from './useListActions'

/**
 * Takes one tune out of a list, then offers Undo in a toast named for the list, so every screen
 * that removes a tune behaves the same. A second press on an item still being removed does
 * nothing. Each failure, the undo's included, goes to `onError`, which a new removal clears.
 */
export function useRemoveFromList({
  source,
  onError,
}: {
  /** Where the removal was asked for, as analytics reports it. */
  source?: Source
  onError: (message: string | null) => void
}): (listId: string, itemId: string, listName: string | undefined) => Promise<void> {
  const actions = useListActions()
  const toast = useToast()
  // A ref rather than state: two presses in one tick both read the same committed state.
  const removing = useRef(new Set<string>())
  return async (listId, itemId, listName) => {
    if (removing.current.has(itemId)) return
    removing.current.add(itemId)
    onError(null)
    let undo: () => Promise<void>
    try {
      undo = await actions.removeItem(listId, itemId, source)
    } catch (caught) {
      onError(messageFor(caught))
      return
    } finally {
      removing.current.delete(itemId)
    }
    // A list not yet read has no name for the toast.
    if (listName === undefined) return
    toast.show(removedFromListToast(1, listName), () => {
      undo().catch((caught: unknown) => onError(messageFor(caught)))
    })
  }
}
