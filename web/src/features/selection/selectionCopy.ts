import type { TuneStatus } from '../../api/vocabulary'
import { STATUS_LABELS } from '../../constants'
import { ARCHIVE, UNARCHIVE } from '../tune/archiveLabels'
import { countTunes, countTunesTitleCase, formatCount } from '../../text/format'

export const SELECT_ALL = 'Select All'
export const DESELECT_ALL = 'Deselect All'
export const SET_STATUS = 'Set Status'
/** The row menu item that opens selection with that row selected. */
export const SELECT = 'Select'
export const EDIT_SELECTED = 'Edit'
/** A bulk edit row whose tunes disagree. */
export const MIXED = 'Mixed'
export const EDIT_ONLY_CHANGED = 'Only fields you change are saved.'
export const SAVE_EDIT = 'Save'
/** A yes or no field's choices in a bulk edit, which needs a third state a toggle lacks. */
export const YES = 'Yes'
export const NO = 'No'

export const selectedTitle = (n: number) => `${formatCount(n)} Selected`
export const editTunesTitle = (n: number) => `Edit ${countTunesTitleCase(n)}`

export const setStatusLabel = (n: number, status: TuneStatus) =>
  `Set ${countTunes(n)} to ${STATUS_LABELS[status]}`

/** The More-menu item that archives (or, when `archive` is false, restores) `n` tunes. */
export const archiveLabel = (n: number, archive: boolean) =>
  `${archive ? ARCHIVE : UNARCHIVE} ${countTunesTitleCase(n)}`

export const removeFromListLabel = (n: number) => `Remove ${formatCount(n)} from List`
export const deleteTunesLabel = (n: number) => `Delete ${countTunesTitleCase(n)}`

export const archivedToast = (n: number, archive: boolean) =>
  `${archive ? ARCHIVE : UNARCHIVE}d ${countTunes(n)}`
export const removedFromListToast = (n: number, listName: string) =>
  `Removed ${countTunes(n)} from ${listName}`
export const editedToast = (n: number) => `Edited ${countTunes(n)}`
export const createdListToast = (n: number, listName: string) =>
  `Created ${listName} with ${countTunes(n)}`
export const addedToListToast = (n: number, listName: string) =>
  `Added ${countTunes(n)} to ${listName}`

/** The name of the phone's bar of bulk actions. */
export const SELECTION_ACTIONS = 'Selection actions'

/** The More cell's caption on the phone's bar; its name stays `MORE_ACTIONS`. */
export const MORE_CAPTION = 'More'
