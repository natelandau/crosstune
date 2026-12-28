import { clerk, setupClerkTestingToken } from '@clerk/testing/playwright'
import { expect, test, type Locator, type Page } from '@playwright/test'
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { ADD_TUNE, TUNE_LIST } from '../src/features/catalog/catalogCopy'
import { NEW_RECORDING, STOP } from '../src/features/capture/recordCopy'
import { RECORDING_NAME_LABEL } from '../src/features/recordings/recordingCopy'
import { UNFILED_HEADER } from '../src/features/recordings/recordingsCopy'
import { DETAILS, LISTEN } from '../src/features/recording/recordingPageCopy'
import { RECORDING } from '../src/text/format'
import {
  ACCOUNT,
  SYNC_AND_STORAGE,
  SYNC_NOW,
  SETTINGS_CATEGORIES,
  TUNES,
} from '../src/features/settings/settingsCopy'
import { TUNE_TITLE_LABEL } from '../src/features/tune/tuneFormCopy'
import { PLAY_FIRST } from '../src/features/tune/playSourceText'
import { KEY_TILE_EMPTY } from '../src/features/tune/tuneScreenCopy'
import { TUNE } from '../src/features/tune/tunePageCopy'
import {
  ACCOUNT_BUTTON,
  PHONE_TABS,
  RECORD_LABEL,
  TABS,
  tabLabel,
  TAB_BAR,
} from '../src/layout/tabs'
import { SKIP, WALKTHROUGH_LABEL } from '../src/features/walkthrough/walkthroughCopy'
import { TIP_RULES, tipStorageKey } from '../src/features/tips/tips'
import { e2eUserEmails } from './users'
import { KEY } from '../src/ui/keyName'

export function unique(name: string): string {
  return `${name} ${Date.now().toString(36)}`
}

/** Quote a fixture name for a `RegExp`, so a title's own punctuation stays literal. */
export function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
}

/** The worker's user, once this worker process has given it a comp. */
let compedEmail: string | null = null

/**
 * Sign in as this worker's own user, on Premium, so a worker's tests can make more recordings
 * than a free account holds. A retry keeps the worker's index, so it keeps the user.
 */
export async function signIn(page: Page): Promise<void> {
  const emails = e2eUserEmails()
  const emailAddress = emails[test.info().parallelIndex]
  if (!emailAddress) {
    throw new Error(`E2E_CLERK_USER_EMAILS names ${emails.length} users, too few for this worker`)
  }
  await signInAs(page, emailAddress)
  if (compedEmail === emailAddress) return
  // The account exists in the e2e database only after its first sync.
  grantComp(await signedInUserId(page))
  compedEmail = emailAddress
  // The page's first sync pulled the free plan.
  await page.reload()
  await expectSynced(page)
}

/**
 * Sign in as an arbitrary Clerk user, such as a throwaway one a test owns outright. Pass
 * `newAccount` on the first sign-in to an account made moments ago, which opens the first-run
 * walkthrough over the app; the helper skips it. Every one-time tip is marked done, since a tip
 * card is a row of the list it explains and would change the counts a spec checks.
 */
export async function signInAs(
  page: Page,
  emailAddress: string,
  { newAccount = false }: { newAccount?: boolean } = {},
): Promise<void> {
  await setupClerkTestingToken({ page })
  // Written before any page script runs, so sign-in and the first sync keep their own timing.
  await page.addInitScript(
    ([storageKey, done]) =>
      localStorage.setItem(storageKey, JSON.stringify({ unlocked: [], done })),
    [tipStorageKey(await clerkUserIdByEmail(emailAddress)), Object.keys(TIP_RULES)] as const,
  )
  await page.goto('/')
  await clerk.signIn({ page, emailAddress })
  // The page signed in starts the first sync, which creates a new account. Loading the page
  // again could cancel that request after the server made the account, and the next sync would
  // never report it as created, so a new account stays on this page.
  if (newAccount) {
    await page
      .getByRole('dialog', { name: WALKTHROUGH_LABEL })
      .getByRole('button', { name: SKIP, exact: true })
      .click()
    await expect(page.getByRole('dialog', { name: WALKTHROUGH_LABEL })).toBeHidden()
  } else {
    await page.goto('/')
  }
  await expectSynced(page)
}

/** The Clerk ID of the user signed in on `page`. */
async function signedInUserId(page: Page): Promise<string> {
  const id = await page.evaluate(() => window.Clerk?.user?.id)
  if (!id) throw new Error(`Clerk has no signed-in user on ${page.url()}`)
  return id
}

const CLERK_USERS_URL = 'https://api.clerk.com/v1/users'

function clerkSecretKey(): string {
  const key = process.env.CLERK_SECRET_KEY
  if (!key) throw new Error('CLERK_SECRET_KEY is not set')
  return key
}

/**
 * Create a user this suite owns outright, so a deletion test never touches the shared fixture
 * account. The `+clerk_test` address keeps it inside Clerk's test mode, and skipping the
 * password requirement is what lets a bare email address create a user at all.
 */
export async function createThrowawayUser(): Promise<{ id: string; emailAddress: string }> {
  const emailAddress = `e2e-delete-${crypto.randomUUID()}+clerk_test@example.com`
  const response = await fetch(CLERK_USERS_URL, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${clerkSecretKey()}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      email_address: [emailAddress],
      skip_password_requirement: true,
      // The Clerk instance requires legal consent on every user created through the API.
      legal_accepted_at: new Date().toISOString(),
    }),
  })
  if (!response.ok) {
    throw new Error(
      `Clerk answered ${response.status} creating a throwaway user: ${await response.text()}`,
    )
  }
  const user = (await response.json()) as { id: string }
  try {
    await waitForClerkLookup(user.id, emailAddress)
  } catch (error) {
    // The caller never learns the ID, so no one else can remove the user.
    try {
      await removeClerkUser(user.id)
    } catch (removalError) {
      // A test report prints the message and the cause, but not the list of errors.
      throw new AggregateError(
        [error, removalError],
        `The throwaway user ${user.id} could not be removed after its lookup failed: ${String(error)}`,
        { cause: removalError },
      )
    }
    throw error
  }
  return { id: user.id, emailAddress }
}

/**
 * Waits until Clerk finds a new user by email. Clerk answers the create before its lookup by
 * email, which sign-in uses, can see the user, so signing in at once can find no one.
 */
async function waitForClerkLookup(id: string, emailAddress: string): Promise<void> {
  const url = `${CLERK_USERS_URL}?email_address=${encodeURIComponent(emailAddress)}`
  await expect
    .poll(
      async () => {
        const response = await fetch(url, {
          headers: { Authorization: `Bearer ${clerkSecretKey()}` },
        })
        if (!response.ok) return `Clerk answered ${response.status}`
        const users = (await response.json()) as { id: string }[]
        return users.some((user) => user.id === id)
      },
      {
        message: `Clerk never found the throwaway user ${emailAddress} by email`,
        timeout: 15_000,
      },
    )
    .toBe(true)
}

/** The Clerk ID of the user with `emailAddress`. */
async function clerkUserIdByEmail(emailAddress: string): Promise<string> {
  const url = `${CLERK_USERS_URL}?email_address=${encodeURIComponent(emailAddress)}`
  const response = await fetch(url, { headers: { Authorization: `Bearer ${clerkSecretKey()}` } })
  if (!response.ok) {
    throw new Error(`Clerk answered ${response.status} looking up ${emailAddress}, expected 200`)
  }
  const users = (await response.json()) as { id: string }[]
  const id = users[0]?.id
  if (!id) throw new Error(`Clerk has no user ${emailAddress}, expected one`)
  return id
}

/** Clean up a throwaway user regardless of how the test that created it fared. */
export async function removeClerkUser(id: string): Promise<void> {
  const response = await fetch(`${CLERK_USERS_URL}/${id}`, {
    method: 'DELETE',
    headers: { Authorization: `Bearer ${clerkSecretKey()}` },
  })
  if (!response.ok && response.status !== 404) {
    throw new Error(`Clerk answered ${response.status} deleting ${id}`)
  }
}

const REPO_ROOT = fileURLToPath(new URL('../..', import.meta.url))

/** Give a user in the e2e database Premium with no end. */
function grantComp(clerkUserId: string): void {
  execFileSync('just', ['api::e2e-comp', clerkUserId], { cwd: REPO_ROOT, stdio: 'pipe' })
}

/** Leave a user in the e2e database on the free plan, with a comp that has ended. */
export function endComp(clerkUserId: string): void {
  execFileSync('just', ['api::e2e-comp', clerkUserId, '--ended'], {
    cwd: REPO_ROOT,
    stdio: 'pipe',
  })
}

/** The phone's bottom bar, which holds the four destinations and the round Record button. */
const tabBar = (page: Page): Locator => page.getByRole('navigation', { name: TAB_BAR })

/** The landmark that holds a tune's page. */
export const tunePage = (page: Page): Locator => page.getByRole('main', { name: TUNE })

/**
 * A row of tunes, in the catalog or on a list's page, named for the title and then for the
 * tune's key, status, and tunings. A picker's rows are named for what a press does instead.
 */
export const tuneRow = (page: Page, title: string): Locator =>
  page
    .getByRole('grid', { name: TUNE_LIST })
    .getByRole('row', { name: new RegExp(`^${escapeRegExp(title)},`) })

/** A destination, by its id, such as `catalog`. */
export type Tab = (typeof TABS)[number]['tab']

const spec = (id: Tab) => TABS.find((tab) => tab.tab === id)!

const within = (path: string, href: string) => path === href || path.startsWith(`${href}/`)

/**
 * Open a destination from the tab bar, or Settings from the account button. A destination
 * reopens where it was left, and a second tap on the current one returns to its root, so by
 * default this taps again until the root is showing. Pass `root: false` to stay where the
 * destination was left.
 */
export async function openTab(
  page: Page,
  id: Tab,
  { root = true }: { root?: boolean } = {},
): Promise<void> {
  if (id === 'settings') return openSettings(page, root)
  const { label, href } = spec(id)
  const tab = tabBar(page).getByRole('link', { name: label, exact: true })
  const path = () => new URL(page.url()).pathname
  await tab.click()
  await expect.poll(path).toMatch(new RegExp(`^${href}(/|$)`))
  if (root && path() !== href) {
    await tab.click()
    await expect.poll(path).toBe(href)
  }
}

/**
 * Open Settings from the account button, which only a tab's root screen shows. From deeper in a
 * tab it goes through another tab's root, so the tab it leaves keeps its place.
 */
async function openSettings(page: Page, root: boolean): Promise<void> {
  const { label, href } = spec('settings')
  const path = () => new URL(page.url()).pathname
  if (!within(path(), href)) {
    // Off a tab's root the account button is absent, so the detour never waits on it.
    if (!PHONE_TABS.some((id) => path() === spec(id).href)) {
      const here = PHONE_TABS.find((id) => within(path(), spec(id).href))
      await openTab(
        page,
        PHONE_TABS.find((id) => id !== here)!,
      )
    }
    await page.getByRole('main').getByRole('link', { name: ACCOUNT_BUTTON, exact: true }).click()
    await expect.poll(path).toMatch(new RegExp(`^${href}(/|$)`))
  }
  // Each page under Settings goes Back to its parent, named for Settings.
  while (root && path() !== href) {
    const before = path()
    await page.getByRole('main').getByRole('link', { name: label, exact: true }).click()
    await expect.poll(path).not.toBe(before)
  }
}

/** Open one of the Settings categories, such as Tunes, from the Settings root. */
export async function openSetting(page: Page, name: string): Promise<void> {
  await openTab(page, 'settings')
  // A category's row is named for it, then for a summary of what it holds.
  await page
    .getByRole('grid', { name: SETTINGS_CATEGORIES })
    .getByRole('row', { name: new RegExp(`^${escapeRegExp(name)}(,|$)`) })
    .click()
  await expect(page.getByRole('main', { name, exact: true })).toBeVisible()
}

/** Open the account page from the block that leads the Settings root, named for `who`. */
export async function openAccount(page: Page, who: string): Promise<void> {
  await openTab(page, 'settings')
  await page
    .getByRole('main', { name: tabLabel('settings'), exact: true })
    .getByRole('link', { name: new RegExp(`^${escapeRegExp(who)}`) })
    .click()
  await expect(page.getByRole('main', { name: ACCOUNT, exact: true })).toBeVisible()
}

/**
 * Turn a settings switch on or off. Its input is visually hidden inside the label, so the
 * press goes to the label, as a tap does.
 */
export async function setSwitch(page: Page, toggle: Locator, on: boolean): Promise<void> {
  await expect(toggle).toBeAttached()
  if ((await toggle.isChecked()) === on) return
  await page.locator('label', { has: toggle }).click()
  await (on ? expect(toggle).toBeChecked() : expect(toggle).not.toBeChecked())
}

/**
 * Mark an instrument as played through Settings, so the tuning field and filter for it appear.
 * A fresh database has no settings row, so nothing is played until a test says so. The page is
 * left on the Tunes page.
 */
export async function playInstrument(page: Page, name: string): Promise<void> {
  await openSetting(page, TUNES)
  await setSwitch(page, page.getByRole('switch', { name, exact: true }), true)
}

/**
 * Wait for a sync run that finished clean after `after`, so an idle indicator left over
 * from an earlier run never passes for the run the test just triggered.
 */
export async function expectSynced(page: Page, after = ''): Promise<void> {
  // A screen on its way out keeps its own badge until it has gone, so more than one can match.
  // They all read the same store, so the first reports the same state as the one on screen.
  const indicator = page.getByTestId('sync-status').first()
  await expect
    .poll(
      async () => {
        const [status, syncedAt] = await Promise.all([
          indicator.getAttribute('data-status'),
          indicator.getAttribute('data-synced-at'),
        ])
        return status === 'idle' && syncedAt !== null && syncedAt > after
      },
      { timeout: 30_000 },
    )
    .toBe(true)
}

/**
 * Wait until no sheet, menu, or dialog is on screen. One stays in the page for the length of
 * its closing animation, and while it does the page behind it is inert, so the next control
 * there is neither found nor clickable. A menu is a sheet on touch and a popover on pointer.
 */
export async function expectNoOverlay(page: Page): Promise<void> {
  await expect(page.locator('[role="dialog"], [role="alertdialog"], [role="menu"]')).toHaveCount(0)
}

/** Add a tune from the catalog root with its title and key, landing on its page. */
export async function addTune(page: Page, title: string, key: string): Promise<void> {
  // The screen's own Add tune control, which leads the page, not the one an empty catalog offers.
  await page
    .getByRole('main', { name: tabLabel('catalog'), exact: true })
    .getByRole('button', { name: ADD_TUNE, exact: true })
    .first()
    .click()
  await page.getByRole('textbox', { name: TUNE_TITLE_LABEL, exact: true }).fill(title)
  await page.keyboard.press('Enter')
  await expect(tunePage(page).getByRole('heading', { name: title, level: 1 })).toBeVisible()
  await tunePage(page).getByRole('button', { name: KEY_TILE_EMPTY, exact: true }).click()
  await page
    .getByRole('listbox', { name: KEY })
    .getByRole('option', { name: key, exact: true })
    .click()
  await page.keyboard.press('Escape')
}

// The press-and-hold rule of LONG_PRESS_MS in src/ui/RowSwipe.tsx, with room for a slow frame.
// Nothing on screen marks the moment a hold counts, so the hold is a gesture of this length.
const HOLD_MS = 700

interface Point {
  x: number
  y: number
}

/**
 * Play a touch gesture: a press at `from`, held for `holdMs`, then moved to `to` and lifted.
 * A row's swipe, hold, and drag answer only a touch pointer, and Playwright's own touchscreen
 * only taps, so the gesture goes through the DevTools protocol, which the page sees as touch.
 */
async function touchGesture(
  page: Page,
  from: Point,
  { holdMs = 0, to = from, steps = 12 }: { holdMs?: number; to?: Point; steps?: number } = {},
): Promise<void> {
  const cdp = await page.context().newCDPSession(page)
  try {
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [from] })
    if (holdMs > 0) await page.waitForTimeout(holdMs)
    if (to.x !== from.x || to.y !== from.y) {
      for (let step = 1; step <= steps; step += 1) {
        const x = from.x + ((to.x - from.x) * step) / steps
        const y = from.y + ((to.y - from.y) * step) / steps
        await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x, y }] })
      }
    }
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] })
  } finally {
    await cdp.detach()
  }
}

/** Measure a row once it has stopped moving, for a gesture aimed at that one measurement. */
async function settledCenter(row: Locator): Promise<Point> {
  await row.scrollIntoViewIfNeeded()
  // A row still arriving, behind a filter or a dismissed sheet, would take the press where it
  // no longer is.
  await expectSettled(row)
  const box = await row.boundingBox()
  if (!box) throw new Error(`${row} is not visible`)
  return { x: box.x + box.width / 2, y: box.y + box.height / 2 }
}

/** Whether a row's swipe actions are open, as the row itself reports it. */
export const swipeState = (row: Locator): Locator => row.locator('[data-swipe]')

/** Swipe a row left with a finger, far and fast enough to open its actions. */
export async function swipeLeft(page: Page, row: Locator): Promise<void> {
  // The page behind an overlay is inert, so a gesture on it would land on the overlay instead.
  await expectNoOverlay(page)
  await expect(async () => {
    const from = await settledCenter(row)
    await touchGesture(page, from, { to: { x: from.x - 200, y: from.y } })
    await expect(swipeState(row)).toHaveAttribute('data-swipe', 'open', { timeout: 1000 })
  }).toPass({ timeout: 20_000 })
}

/** Press and hold a row with a finger, then lift, which opens the row's menu. */
export async function openRowMenu(page: Page, row: Locator, name: string): Promise<Locator> {
  await expectNoOverlay(page)
  await touchGesture(page, await settledCenter(row), { holdMs: HOLD_MS })
  const menu = page.getByRole('menu', { name, exact: true })
  await expect(menu).toBeVisible()
  return menu
}

/** Hold a row with a finger, then drag it until it lies just past `target`, and lift. */
export async function dragRow(page: Page, row: Locator, target: Locator): Promise<void> {
  await expectNoOverlay(page)
  const from = await settledCenter(row)
  const box = await target.boundingBox()
  if (!box) throw new Error(`${target} is not visible`)
  await touchGesture(page, from, {
    holdMs: HOLD_MS,
    to: { x: from.x, y: box.y + box.height * 0.75 },
    steps: 20,
  })
}

/**
 * Wait until an element stops moving. A row keeps animating into place after the finger
 * lifts, and a tap that lands during that drops, as a person's would not.
 */
export async function expectSettled(target: Locator): Promise<void> {
  let previous: string | undefined
  await expect
    .poll(
      async () => {
        const box = JSON.stringify(await target.boundingBox())
        const settled = box === previous
        previous = box
        return settled
      },
      { intervals: [50] },
    )
    .toBe(true)
}

/** The label a new recording takes from the time it was made. */
export const DEFAULT_LABEL = /\d{4}-\d{2}-\d{2} \d{2}:\d{2}/

/** Record from the round Record button for at least `seconds`, landing on Recordings with the new row unfiled. */
export async function recordUnfiled(page: Page, seconds: number): Promise<Locator> {
  await tabBar(page).getByRole('button', { name: RECORD_LABEL }).click()
  const sheet = page.getByRole('dialog', { name: NEW_RECORDING })
  const timer = sheet.getByRole('timer')
  await expect(timer).toBeVisible()
  await expect(timer).toHaveText(new RegExp(`^0:0[${seconds}-9]$`), { timeout: 15_000 })
  await sheet.getByRole('button', { name: STOP, exact: true }).click()
  await expect(page).toHaveURL(/\/recordings$/)
  const row = page.getByRole('grid', { name: UNFILED_HEADER, exact: true }).getByRole('row').first()
  await expect(row).toContainText(DEFAULT_LABEL)
  return row
}

/** Nudge the sync loop from the Sync and storage page. The page is left there. */
export async function syncNow(page: Page): Promise<void> {
  await openSetting(page, SYNC_AND_STORAGE)
  await page.getByRole('button', { name: SYNC_NOW, exact: true }).click()
}

/**
 * Wait until `row` settles out of the upload/transcode pipeline, nudging the sync loop from
 * Settings along the way in case it is between passes or backing off. `restore` returns to
 * wherever `row` is shown after that nudge; the Recordings tab by default.
 *
 * It can return while the server is still transcoding: a row with no busy label is not yet a
 * `ready` recording. A test that changes the plan or quota afterward first polls the
 * recording's synced `state` until it is `ready`, as the export spec does.
 */
export async function waitForReady(
  page: Page,
  row: Locator,
  { timeout = 60_000, restore }: { timeout?: number; restore?: () => Promise<void> } = {},
): Promise<void> {
  const busy = /Waiting to upload|Uploading|Processing/
  await expect
    .poll(
      async () => {
        const text = (await row.textContent()) ?? ''
        if (busy.test(text)) {
          await syncNow(page)
          if (restore) await restore()
          else await openTab(page, 'recordings')
        }
        return row.textContent()
      },
      { timeout, intervals: [3_000] },
    )
    .not.toMatch(busy)
}

/** The landmark that holds a recording's page. */
export const recordingPage = (page: Page): Locator => page.getByRole('main', { name: RECORDING })

/**
 * A row of the recording page's attributes, by its label and the value it shows, or any value.
 * Each row is a button named for both, which opens the row's editor.
 */
export const recordingAttribute = (page: Page, label: string, value?: string): Locator =>
  recordingPage(page).getByRole('button', {
    name: value === undefined ? new RegExp(`^${escapeRegExp(label)}, `) : `${label}, ${value}`,
    exact: true,
  })

/**
 * Play a recording row the way a musician does: its slot plays it, and on a device that does
 * not hold its audio the slot fetches it first. A tap anywhere else on the row opens its page.
 */
export async function playRecording(row: Locator): Promise<void> {
  const download = row.getByRole('button', { name: /^Download / })
  // The slot reads Play and the recording's name; the row's Play First action is not it.
  const play = row.getByRole('button', {
    name: new RegExp(`^(?!${escapeRegExp(PLAY_FIRST)}$)Play `),
  })
  await expect(play.or(download)).toBeVisible({ timeout: 30_000 })
  if (await download.isVisible()) await download.click()
  await play.click({ timeout: 30_000 })
}

/**
 * Open the page of the recording on `row` with a tap on its `label`, clear of the tune line a
 * filed row carries under it and of the slot, which are controls of their own.
 */
export async function openRecordingPage(
  row: Locator,
  label: string | RegExp = DEFAULT_LABEL,
): Promise<Locator> {
  const page = row.page()
  await row.getByText(label).first().click()
  const opened = recordingPage(page)
  await expect(opened.getByRole('heading', { level: 1 })).toBeVisible()
  return opened
}

/**
 * Show one of the recording page's tabs. A wide page shows Listen beside the details and has
 * no tabs, so there it does nothing.
 */
async function showTab(page: Page, name: string, wideContent: Locator): Promise<void> {
  const tab = recordingPage(page).getByRole('tab', { name, exact: true })
  // The title draws before the page measures its width, which decides tabs or the wide layout.
  await expect(tab.or(wideContent).first()).toBeVisible()
  if ((await tab.count()) === 0) return
  await tab.click()
  await expect(tab).toHaveAttribute('aria-selected', 'true')
}

/** Show the open recording page's Details, where its attribute rows are. */
export async function showDetails(page: Page): Promise<void> {
  // A wide page has no tabs: its Details heads a region under the player.
  await showTab(
    page,
    DETAILS,
    recordingPage(page).getByRole('region', { name: DETAILS, exact: true }),
  )
}

/** Show Listen on the open recording page, and return the player it holds. */
export async function showListen(page: Page): Promise<Locator> {
  await showTab(page, LISTEN, page.locator('[data-practice]'))
  const listen = page.locator('[data-practice]')
  await expect(listen).toBeVisible()
  return listen
}

/** Open the page of the recording on `row`, then its Listen player. */
export async function openListen(
  row: Locator,
  label: string | RegExp = DEFAULT_LABEL,
): Promise<Locator> {
  await openRecordingPage(row, label)
  return showListen(row.page())
}

/**
 * Rename the recording whose page is open through its title, which a tap opens as a field. A
 * recording's default label is only minute-precise, so a second device can find the row by a
 * `unique()` name where two recordings made in the same minute would share a label.
 */
export async function renameRecording(page: Page, name: string): Promise<void> {
  const opened = recordingPage(page)
  // On a phone the page slides over the list, whose title shows until the slide ends.
  await expect(
    opened
      .getByRole('tab', { name: LISTEN, exact: true })
      .or(opened.getByRole('region', { name: DETAILS, exact: true })),
  ).toBeVisible()
  const title = opened.getByRole('heading', { level: 1 }).filter({ visible: true })
  await expect(title).toHaveCount(1)
  // Until the recording loads the title is empty, and a click on it starts no rename.
  await expect(title).toHaveText(/\S/)
  await title.click()
  const field = opened.getByRole('textbox', { name: RECORDING_NAME_LABEL, exact: true })
  await field.fill(name)
  await field.press('Enter')
  await expect(field).toHaveCount(0)
  await expect(opened.getByRole('heading', { name, level: 1, exact: true })).toBeVisible()
}

/** Nudge the transfer loop from Settings, then return to the Recordings root. */
export async function nudgeSync(page: Page): Promise<void> {
  await syncNow(page)
  await openTab(page, 'recordings')
}

export interface StubbedResult {
  url: string
  provider: string
  provider_ref: string | null
  title: string
  subtitle: string | null
  artwork_url: string | null
}

export interface StubbedGroup {
  provider: string
  status: 'results' | 'search_only' | 'unavailable'
  results: StubbedResult[]
  search_url: string
}

/**
 * Answer every music search with the `groups` for the services it asks for, so no run reaches
 * a real service. Returns the request bodies seen, in order, for a test to assert on.
 */
export async function stubSearch(page: Page, groups: StubbedGroup[]): Promise<SearchBody[]> {
  const seen: SearchBody[] = []
  await page.route('**/v1/links/search**', async (route) => {
    const body = route.request().postDataJSON() as SearchBody
    seen.push(body)
    const asked = requestedProviders(body)
    await route.fulfill({
      json: { groups: groups.filter((group) => asked.includes(group.provider)) },
    })
  })
  return seen
}

/** The JSON body of a search request. */
export interface SearchBody {
  q: string
  providers: string[]
  country: string
}

/** The services a search request asked for. */
export function requestedProviders(body: SearchBody): string[] {
  return body.providers
}
