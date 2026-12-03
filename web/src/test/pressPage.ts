import { page } from 'vitest/browser'

/** A point in the window, and how long the button stays down. */
interface PagePress {
  position: { x: number; y: number }
  delay?: number
}

/**
 * Clicks the page with the real pointer at a point, as a person does to leave a field or dismiss
 * a popover. Never `document.body` as the target: Vitest finds it by the text it holds, and a
 * screen reader message can leave that text before the click lands.
 */
export const pressPage = (press: PagePress): Promise<void> => page.getByCss('body').click(press)

/**
 * Clicks an open sheet's backdrop near the top of the window, clear of a sheet or a centered
 * dialog.
 */
export const pressBackdrop = (): Promise<void> =>
  page.getByCss('[data-sheet-scrim]').click({ position: { x: 20, y: 10 } })
