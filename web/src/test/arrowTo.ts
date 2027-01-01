import { expect } from 'vitest'
import { userEvent, type Locator } from 'vitest/browser'

/** Presses the right arrow from a focused row until `control`, one of its controls, has focus. */
export async function arrowTo(control: Locator) {
  for (let step = 0; step < 4 && document.activeElement !== control.element(); step++) {
    const before = document.activeElement as HTMLElement
    await userEvent.keyboard('{ArrowRight}')
    await expect.element(before).not.toHaveFocus()
  }
  await expect.element(control).toHaveFocus()
}
