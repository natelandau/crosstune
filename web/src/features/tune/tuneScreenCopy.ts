/** A catalog or list row's Edit, which opens the tune's page to edit it in place. */
export const EDIT_TUNE = 'Edit'
/** The page's More entry that opens the full tune form. */
export const EDIT_ALL_DETAILS = 'Edit All Details'
/** The name of the lyrics reader's control that edits the lyrics. */
export const EDIT_LYRICS = 'Edit Lyrics'
export const ADD_TO_LIST_TITLE = 'Add to a List'
/** The Lyrics section's tile, which opens the lyrics reader. */
export const OPEN_LYRICS = 'Open Lyrics'

/** The headings of a tune page's sections, in the order the page shows them. */
export const RECORDINGS_SECTION = 'Recordings'
export const LYRICS_SECTION = 'Lyrics'
export const SCANS_SECTION = 'Scans and Images'
export const NOTES_SECTION = 'Notes'

/** The dashed buttons that stand in for an empty Lyrics or Scans and Images section. */
export const ADD_LYRICS = 'Add Lyrics'
export const ADD_SCAN = 'Add Scan'
/** On Add Scan while a tune's first scan is read and added. */
export const ADDING_SCAN = 'Adding scan…'

/** The key tile of a tune with no key. */
export const KEY_TILE_EMPTY = 'Add Key'

/** The toast after a tune is created from the catalog search, which offers Undo. */
export function addedMessage(title: string): string {
  return `Added ${title}`
}

/** On the new tune page, which shows the title it could not add. */
export const TUNE_NOT_ADDED = 'The tune could not be added. Try again.'
export const tuneNotAddedMessage = (title: string) => `“${title}” could not be added. Try again.`
/** After an Undo that could not delete the tune just added. */
export const tuneNotDeletedMessage = (title: string) => `“${title}” could not be deleted.`

/** The toast after an Undo that kept the tune, since something was added to it meanwhile. */
export function keptMessage(title: string): string {
  return `Kept ${title}, since something was added to it`
}
