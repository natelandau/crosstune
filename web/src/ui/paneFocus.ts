/** Whether focus has fallen to the page's body, as it does when the focused element leaves. */
export function isFocusLost(): boolean {
  return !document.activeElement || document.activeElement === document.body
}

/** Runs `restore`, which puts focus somewhere useful, if focus has fallen to the page's body. */
export function restoreFocusIfLost(restore: () => void): void {
  if (isFocusLost()) restore()
}

/**
 * Hands focus to `target`, such as a page's title, when the element that held it leaves. Marked
 * as a hand-off, so focus.css draws it no ring, and focused without scrolling.
 */
export function focusPaneTarget(target: HTMLElement): void {
  if (!target.hasAttribute('tabindex')) target.tabIndex = -1
  target.setAttribute('data-pane-focus', '')
  target.focus({ preventScroll: true })
}
