import { restoreFocusIfLost } from './paneFocus'

// What to run once each dialog has left the page.
const waiting = new Map<Element, () => void>()

/**
 * Runs `restore` if focus has fallen to the page. A dialog that is closing, such as a delete's
 * question, holds focus until its exit ends, so this waits for it, and leaves focus alone if it
 * then goes back to the dialog's trigger or anywhere else.
 */
export function restoreFocusAfterDialog(restore: () => void): void {
  moveFocusAfterDialog(() => restoreFocusIfLost(restore))
}

/**
 * Runs `move` once the dialog that holds focus has left the page, or now when none does. Unlike
 * `restoreFocusAfterDialog`, it also runs when focus went back to the dialog's trigger, for a
 * trigger that now does something else.
 */
export function moveFocusAfterDialog(move: () => void): void {
  const dialog = document.activeElement?.closest('[role="dialog"], [role="alertdialog"]')
  if (dialog) waiting.set(dialog, move)
  else move()
}

/** Every sheet, dialog, and menu calls this once it has left the page, its exit included. */
export function reportDialogLeft(): void {
  for (const [dialog, move] of waiting) {
    if (dialog.isConnected) continue
    waiting.delete(dialog)
    // A frame later, once React Aria has had its turn to hand focus back to the trigger.
    requestAnimationFrame(move)
  }
}
