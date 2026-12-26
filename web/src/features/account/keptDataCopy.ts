// Free of imports so the end-to-end specs can read the copy without loading the app.

/** Heading of the account-deleted screen. */
export const ACCOUNT_DELETED_TITLE = 'Your account was deleted'
/** Account-deleted screen body when recordings are listed. */
export const ACCOUNT_DELETED_BODY_WITH_LIST =
  'Your Crosstune account no longer exists. These recordings are still on this device. Export them to keep a copy.'
/** Account-deleted screen body when no recordings are listed. */
export const ACCOUNT_DELETED_BODY_EMPTY = 'Your Crosstune account no longer exists.'
/** Export button on a kept-data screen when it lists one item. */
export const EXPORT_ONE_ITEM = 'Export 1 Item'
/**
 * Export button on a kept-data screen, counting every item the screen lists. `shownCount` is
 * the count as written, which the caller formats since this file has no imports.
 */
export function exportItemsLabel(count: number, shownCount = String(count)): string {
  if (count === 1) return EXPORT_ONE_ITEM
  return `Export ${shownCount} Items`
}
/** Account-deleted screen button that removes the kept data. */
export const DELETE_EVERYTHING_FROM_DEVICE = 'Delete Everything from This Device'
/** Title of the question the account-deleted screen asks before Delete when it shows titles. */
export const DELETE_EVERYTHING_CONFIRM_TITLE = 'Delete everything from this device?'
/** Message of the question the account-deleted screen asks before Delete. */
export const DELETE_EVERYTHING_CONFIRM_BODY =
  'These recordings and scans are not saved anywhere else. This cannot be undone.'
/** Heading of the kept-data review screen. */
export const KEPT_WORK_REVIEW_TITLE = 'Recordings on This Device'
/** Sign-in screen notice while unsent work is kept. */
export const KEPT_WORK_NOTICE =
  "Recordings that haven't uploaded are saved on this device. Sign in to upload them."
/** Sign-in screen notice while a deleted account's recordings are kept. */
export const DELETED_ACCOUNT_NOTICE = 'Recordings from a deleted account are still on this device.'
/** Sign-in screen button that opens the kept-data screen. */
export const REVIEW = 'Review'
/** Heading of the screen shown when the local database is newer than this build. */
export const UPDATE_TITLE = 'Update Crosstune'
/** Body of the newer-database screen. */
export const UPDATE_BODY =
  "This device last ran a newer version of Crosstune, and this version can't open your data safely. Update Crosstune to keep using it. Your recordings and edits stay on this device until you do."
/** Newer-database screen button on the web. */
export const RELOAD = 'Reload'
/**
 * Newer-database screen button in the Apple app, listed so Apple matches it.
 * @public
 */
export const UPDATE = 'Update'
/** Storage warning on a browser that can install to the Home Screen. */
export const STORAGE_WARNING_HOME_SCREEN =
  "This browser may clear recordings that haven't uploaded. Go online to upload them, or install Crosstune to your Home Screen."
/** Storage warning on a desktop browser. */
export const STORAGE_WARNING_DESKTOP =
  "This browser may clear recordings that haven't uploaded. Go online to upload them."
/** Button on the web kept-data screen that removes the kept recordings. */
export const DELETE_FROM_BROWSER = 'Delete These Recordings from This Browser'
/** Title of the Delete question on the review and on the account-deleted screen without titles. */
export const DELETE_KEPT_CONFIRM_TITLE = 'Delete these recordings?'
/** Message of the question the kept-data review asks before Delete. */
export const DELETE_KEPT_CONFIRM_BODY =
  "They haven't uploaded, so they are not saved anywhere else. This cannot be undone."
