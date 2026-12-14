import { page, type Locator } from 'vitest/browser'
import { EDIT_ALL_DETAILS } from '../features/tune/tuneScreenCopy'
import { MORE_ACTIONS } from '../ui/menuCopy'

/**
 * Open the tune page's form the way a person does, from Edit All Details in More. `scope`
 * narrows to one page where several show.
 */
export async function openTuneForm(scope: Pick<Locator, 'getByRole'> = page): Promise<void> {
  await scope.getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: EDIT_ALL_DETAILS }).click()
}
