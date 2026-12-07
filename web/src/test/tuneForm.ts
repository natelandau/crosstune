import { page, type Locator } from 'vitest/browser'
import { EDIT_ALL_DETAILS } from '../features/tune/tuneScreenCopy'
import { EDIT } from '../ui/confirmCopy'
import { MORE_ACTIONS } from '../ui/menuCopy'

/**
 * Open the tune page's form the way a person on `density` does: Edit in the action buttons on
 * touch, Edit all details in More on pointer. `scope` narrows to one page where several show.
 */
export async function openTuneForm(
  density: 'touch' | 'pointer',
  scope: Pick<Locator, 'getByRole'> = page,
): Promise<void> {
  if (density === 'touch') {
    await scope.getByRole('button', { name: EDIT, exact: true }).click()
    return
  }
  await scope.getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: EDIT_ALL_DETAILS }).click()
}
