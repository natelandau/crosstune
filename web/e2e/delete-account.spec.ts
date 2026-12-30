import { expect, test } from '@playwright/test'
import { WELCOME_REASON } from '../src/auth/links'
import {
  CONFIRM_LABEL,
  DELETE_ACCOUNT,
  DELETE_ACCOUNT_TITLE,
  DELETE_CONFIRMATION_TEXT,
} from '../src/features/settings/deleteAccountCopy'
import {
  addTune,
  createThrowawayUser,
  openAccount,
  removeClerkUser,
  signInAs,
  unique,
} from './helpers'

let userId: string | null = null

// In a hook, which runs after a test timeout too. A `finally` in the test may not.
test.afterEach(async () => {
  if (userId !== null) await removeClerkUser(userId)
})

test('deletes the account and lands on sign-in', async ({ page }) => {
  const { id, emailAddress } = await createThrowawayUser()
  userId = id
  await signInAs(page, emailAddress, { newAccount: true })

  await addTune(page, unique("Cooley's"), 'D')

  await openAccount(page, emailAddress)
  await page.getByRole('button', { name: DELETE_ACCOUNT }).click()
  const sheet = page.getByRole('dialog', { name: DELETE_ACCOUNT })
  await expect(sheet.getByRole('heading', { name: DELETE_ACCOUNT_TITLE })).toBeVisible()
  await expect(sheet.getByRole('listitem').filter({ hasText: /^1 tune$/ })).toBeVisible()

  await sheet
    .getByRole('textbox', { name: CONFIRM_LABEL, exact: true })
    .fill(DELETE_CONFIRMATION_TEXT)
  await sheet.getByRole('button', { name: DELETE_ACCOUNT }).click()

  await expect(page.getByText(WELCOME_REASON)).toBeVisible({ timeout: 30_000 })
})
