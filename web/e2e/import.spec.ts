import { expect, test, type Page } from '@playwright/test'
import { fileURLToPath } from 'node:url'
import {
  createThrowawayUser,
  escapeRegExp,
  expectNoOverlay,
  expectSynced,
  openTab,
  removeClerkUser,
  signInAs,
  tuneRow,
} from './helpers'
import type {
  AIFoundTune,
  PushResponse,
  ReadAllowance,
  ReadRequest,
  ReadResponse,
} from '../src/api/types'
import { TUNE_LIST } from '../src/features/catalog/catalogCopy'
import {
  ALLOW_AND_CONTINUE,
  CHOOSE_PHOTOS,
  IMPORT_TUNES,
  LINE_AS_WRITTEN,
  PASTE,
  PASTE_LABEL,
  PHOTOS,
  READ_PHOTOS_QUESTION,
  REVIEW,
  addTunesLabel,
  includeLabel,
  photoPageName,
  tunesAddedTitle,
} from '../src/features/import/importCopy'
import { CONTINUE, DONE } from '../src/ui/confirmCopy'

const PHOTO = fileURLToPath(new URL('./fixtures/scan.jpg', import.meta.url))

const ALLOWANCE: ReadAllowance = {
  used: 0,
  limit: 3,
  photo_pages_this_month: 0,
  photo_pages_per_month: null,
  month_resets_on: null,
}

const foundTune = (title: string, fields: Partial<AIFoundTune> = {}): AIFoundTune => ({
  title,
  key: null,
  modes: [],
  tuning: null,
  status: null,
  genre: null,
  tune_type: null,
  learned_from_names: [],
  performer: null,
  url: null,
  hard_to_read: false,
  position: null,
  not_imported: [],
  ...fields,
})

const SERVICE_PATHS = /^\/v1\/(public\/)?(import|links)\//
const SERVICE_HOSTS =
  /(^|\.)(anthropic\.com|google\.com|googleapis\.com|gstatic\.com|spotify\.com|tidal\.com|music\.apple\.com)$/

/**
 * Fail the test on any request that could reach AI, Google, or a music service. A route that the
 * test adds later answers in its place.
 */
async function refuseServices(page: Page): Promise<void> {
  await page.route(
    ({ hostname, pathname }) => SERVICE_PATHS.test(pathname) || SERVICE_HOSTS.test(hostname),
    async (route) => {
      expect.soft([route.request().url()], 'requests that the test did not answer').toEqual([])
      await route.abort()
    },
  )
  await page.route('**/v1/import/allowance', (route) => route.fulfill({ json: ALLOWANCE }))
}

const importPage = (page: Page, name: string) => page.getByRole('dialog', { name, exact: true })

/** Press a button of the import page with this title. */
const press = (page: Page, title: string, name: string) =>
  importPage(page, title).getByRole('button', { name, exact: true }).click()

/** Open a source from the first page of the import. Its row is named for it, then its detail. */
const openSource = (page: Page, name: string) =>
  importPage(page, IMPORT_TUNES)
    .getByRole('button', { name: new RegExp(`^${escapeRegExp(name)} `) })
    .click()

let userId: string | null = null

// In a hook, which runs after a test timeout too. A `finally` in the test may not.
test.afterEach(async () => {
  if (userId !== null) await removeClerkUser(userId)
})

/**
 * Open the import from the empty catalog of a user made for the test. Only a catalog with no
 * tunes offers it there.
 */
async function openImport(page: Page): Promise<void> {
  const { id, emailAddress } = await createThrowawayUser()
  userId = id
  await signInAs(page, emailAddress, { newAccount: true })
  await refuseServices(page)
  await openTab(page, 'catalog')
  await page.getByRole('button', { name: IMPORT_TUNES, exact: true }).click()
}

/**
 * Check that the review holds exactly `titles`, add them, and find them in the catalog and
 * stored by the API.
 */
async function addReviewedTunes(page: Page, titles: string[]): Promise<void> {
  const review = importPage(page, REVIEW)
  await expect(review.getByRole('checkbox')).toHaveCount(titles.length)
  for (const title of titles) {
    await expect(
      review.getByRole('checkbox', { name: includeLabel(title), exact: true }),
    ).toBeChecked()
  }
  // A sync ends clean even when the API refuses a row, so only its answer shows that it stored them.
  // An error answer has no results, and the app sends the rows again.
  const pushed = page.waitForResponse(
    (response) =>
      response.ok() &&
      new URL(response.url()).pathname === '/v1/sync/push' &&
      (response.request().postData() ?? '').includes(titles[0]!),
  )
  const since = new Date().toISOString()
  await press(page, REVIEW, addTunesLabel(titles.length))

  await expect(
    importPage(page, IMPORT_TUNES).getByRole('heading', {
      name: tunesAddedTitle(titles.length),
      exact: true,
    }),
  ).toBeVisible()
  await press(page, IMPORT_TUNES, DONE)
  await expectNoOverlay(page)

  const { results } = (await (await pushed).json()) as PushResponse
  // The tune, and its entry in the catalog. Other devices show a tune only with both.
  for (const name of ['tunes', 'user_tunes'] as const) {
    expect(
      results.filter(({ table }) => table === name).map(({ status }) => status),
      `what the API did with the rows of ${name}`,
    ).toEqual(titles.map(() => 'applied'))
  }

  await expect(page.getByRole('grid', { name: TUNE_LIST }).getByRole('row')).toHaveCount(
    titles.length,
  )
  for (const title of titles) await expect(tuneRow(page, title)).toBeVisible()
  await expectSynced(page, since)
}

test('imports a pasted list into an empty catalog', async ({ page }) => {
  await openImport(page)
  await openSource(page, PASTE)
  await importPage(page, PASTE)
    .getByRole('textbox', { name: PASTE_LABEL, exact: true })
    .fill('Imported Reel\nImported Spear / Imported Apron')
  await press(page, PASTE, CONTINUE)
  await addReviewedTunes(page, ['Imported Reel', 'Imported Spear', 'Imported Apron'])
})

test('imports the tunes that AI reads in a photo, once it is allowed', async ({ page }) => {
  await openImport(page)
  const reads: ReadRequest[] = []
  const answer: ReadResponse = {
    tunes: [
      foundTune('Photographed Reel', { key: 'G' }),
      foundTune('Photographed Waltz', {
        hard_to_read: true,
        position: { left: 0.1, top: 0.4, right: 0.9, bottom: 0.5 },
      }),
    ],
    allowance: { ...ALLOWANCE, used: 1 },
  }
  await page.route('**/v1/import/read', async (route) => {
    reads.push(route.request().postDataJSON() as ReadRequest)
    await route.fulfill({ json: answer })
  })

  await openSource(page, CHOOSE_PHOTOS)
  const photos = importPage(page, PHOTOS)
  await expect(photos.getByRole('heading', { name: READ_PHOTOS_QUESTION })).toBeVisible()
  await press(page, PHOTOS, ALLOW_AND_CONTINUE)
  await photos.locator('input[type="file"][multiple]').setInputFiles(PHOTO)
  await expect(photos.getByRole('img', { name: photoPageName(0), exact: true })).toBeVisible()
  expect(reads, 'photos sent before Continue').toHaveLength(0)
  await press(page, PHOTOS, CONTINUE)

  await expect(
    importPage(page, REVIEW).getByRole('img', { name: LINE_AS_WRITTEN, exact: true }),
  ).toBeVisible()
  await addReviewedTunes(page, ['Photographed Reel', 'Photographed Waltz'])
  // Every JPEG starts with these characters in base64.
  expect(reads).toEqual([{ image_base64: expect.stringMatching(/^\/9j\//) }])
})
