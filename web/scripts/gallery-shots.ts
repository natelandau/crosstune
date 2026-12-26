#!/usr/bin/env node
// Captures the app for a visual review: the gallery at three widths, at each density, in
// light, dark, and the large text size, then the app's screens on a seeded fixture catalog,
// a few overlays, two frames of each page transition, and a WebKit pass. Headless only, so it
// never takes a window or focus from whoever is using the machine.
//
// The app runs from index.html with `?fixture`, which mounts it on a seeded local database with
// a signed-in test session and no network. `@clerk/react` is aliased to a stub here, so
// the sign-in screen renders with no Clerk instance.

import { mkdir, rm, writeFile } from 'node:fs/promises'
import { createServer as createNetServer, type AddressInfo } from 'node:net'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  chromium,
  webkit,
  type Browser,
  type BrowserContext,
  type Locator,
  type Page,
} from 'playwright'
import { createServer } from 'vite'
import type * as catalogCopy from '../src/features/catalog/catalogCopy.ts'
import type * as filterCopy from '../src/ui/filterCopy.ts'
import type * as keymapCopy from '../src/features/keyboard/keymap.ts'
import type * as locationMapCopy from '../src/ui/LocationMap.tsx'
import type * as menuCopy from '../src/ui/menuCopy.ts'
import type * as playerToolCopy from '../src/ui/player/playerToolCopy.ts'
import type * as practiceCopy from '../src/features/practice/practiceCopy.ts'
import type * as recordingsCopy from '../src/features/recordings/recordingsCopy.ts'
import type * as scanCopy from '../src/features/scans/scanCopy.ts'
import type * as selectionCopy from '../src/features/selection/selectionCopy.ts'
import type * as transportCopy from '../src/features/player/transportCopy.ts'
import type * as tuneFormCopy from '../src/features/tune/tuneFormCopy.ts'
import type * as tunePageCopy from '../src/features/tune/tunePageCopy.ts'
import type * as tuneScreenCopy from '../src/features/tune/tuneScreenCopy.ts'

type Density = 'touch' | 'pointer'
type SyncState = 'error' | 'offline'

interface Viewport {
  width: number
  height: number
}

interface Size extends Viewport {
  name: string
}

interface Look {
  name: string
  appearance: 'light' | 'dark'
  textSize: 'regular' | 'large'
}

interface Opened {
  context: BrowserContext
  page: Page
}

interface AppOptions {
  size: Viewport
  density: Density
  look?: Look
  path: string
  sync?: SyncState
  signIn?: boolean
}

declare global {
  interface Window {
    /** The view transition animations `holdNextTransition` paused, once the transition starts. */
    __held: Animation[] | null
  }
}

// `--web DIR` serves another checkout's web app, such as a base commit's, with this script.
const webFlag = process.argv.indexOf('--web')
const WEB =
  webFlag === -1
    ? fileURLToPath(new URL('..', import.meta.url))
    : resolve(process.argv[webFlag + 1]!)
// `--out DIR` writes the shots there instead.
const outFlag = process.argv.indexOf('--out')
const OUT =
  outFlag === -1
    ? fileURLToPath(new URL('../.cache/gallery-shots/', import.meta.url))
    : `${resolve(process.argv[outFlag + 1]!)}/`
const CLERK_STUB = resolve(WEB, 'src/fixture/clerkStub.tsx')

// Ids and titles from src/fixture/seed.ts.
const TUNE = 'soldier-s-joy'
const TUNE_TITLE = "Soldier's Joy"
const OTHER_TUNE = 'cluck-old-hen'
const OTHER_TITLE = 'Cluck Old Hen'
const LIST = 'thursday-jam'
const LIST_TUNE_TITLE = 'Forked Deer'
const SELECTED_TITLES = ['Angeline the Baker', 'Arkansas Traveler', 'Ashokan Farewell']
const RECORDING_LABEL = 'Porch jam'
// The recording on TUNE the fixture holds audio and loops for, and the loop it leaves unnamed.
const PRACTICE_LABEL = 'Slow practice'
const UNNAMED_LOOP = 'loop-joy-b'
// Finds Soldier's Joy among tunes beside whatever else it matches.
const QUICK_FIND_QUERY = 'so'

// The app's own words for the controls the capture finds, loaded through Vite so a renamed
// label reaches the capture and a removed one fails the type check.
const COPY_MODULES = {
  catalog: '/src/features/catalog/catalogCopy.ts',
  filter: '/src/ui/filterCopy.ts',
  keymap: '/src/features/keyboard/keymap.ts',
  locationMap: '/src/ui/LocationMap.tsx',
  menu: '/src/ui/menuCopy.ts',
  playerTool: '/src/ui/player/playerToolCopy.ts',
  practice: '/src/features/practice/practiceCopy.ts',
  recordings: '/src/features/recordings/recordingsCopy.ts',
  scan: '/src/features/scans/scanCopy.ts',
  selection: '/src/features/selection/selectionCopy.ts',
  transport: '/src/features/player/transportCopy.ts',
  tuneForm: '/src/features/tune/tuneFormCopy.ts',
  tunePage: '/src/features/tune/tunePageCopy.ts',
  tuneScreen: '/src/features/tune/tuneScreenCopy.ts',
} as const

interface Copy {
  catalog: typeof catalogCopy
  filter: typeof filterCopy
  keymap: typeof keymapCopy
  locationMap: typeof locationMapCopy
  menu: typeof menuCopy
  playerTool: typeof playerToolCopy
  practice: typeof practiceCopy
  recordings: typeof recordingsCopy
  scan: typeof scanCopy
  selection: typeof selectionCopy
  transport: typeof transportCopy
  tuneForm: typeof tuneFormCopy
  tunePage: typeof tunePageCopy
  tuneScreen: typeof tuneScreenCopy
}

/** Set once the Vite server is up, before any capture runs. */
let copy: Copy

/** A name that starts with `text`, for controls whose name goes on to a value or a count. */
const startsWith = (text: string) => new RegExp(`^${text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}`)

// The fixture's clock: its seed dates count back from here and every label reads it, so a
// shot changes only when the app does, never with the day it was taken.
const NOW = '2026-10-06T16:00:00.000Z'

const PHONE: Size = { name: '390', width: 390, height: 844 }
const SPLIT: Size = { name: '820', width: 820, height: 1180 }
const DESKTOP: Size = { name: '1280', width: 1280, height: 800 }
const SIZES = [PHONE, SPLIT, DESKTOP]

const DENSITIES: Density[] = ['touch', 'pointer']

const LIGHT: Look = { name: 'light', appearance: 'light', textSize: 'regular' }
const DARK: Look = { name: 'dark', appearance: 'dark', textSize: 'regular' }
const LARGE: Look = { name: 'large-light', appearance: 'light', textSize: 'large' }
const LOOKS = [LIGHT, DARK, LARGE]

/** The frames the app is captured on: each at the density its device has. */
const APP_FRAMES: { size: Size; density: Density }[] = [
  { size: PHONE, density: 'touch' },
  { size: SPLIT, density: 'touch' },
  { size: DESKTOP, density: 'pointer' },
]

/** A port nothing holds now, so the capture runs beside `just dev` on 5173. */
function freePort(): Promise<number> {
  return new Promise((resolve, reject) => {
    const probe = createNetServer()
    probe.once('error', reject)
    probe.listen(0, '127.0.0.1', () => {
      // A TCP listener's address is always an AddressInfo, never a pipe name.
      const { port } = probe.address() as AddressInfo
      probe.close(() => resolve(port))
    })
  })
}

const errors: string[] = []

async function open(
  browser: Browser,
  url: string,
  size: Viewport,
  density: Density,
  look: Look,
): Promise<Opened> {
  const touch = density === 'touch'
  const context = await browser.newContext({
    viewport: { width: size.width, height: size.height },
    deviceScaleFactor: 2,
    hasTouch: touch,
    isMobile: touch,
    colorScheme: look.appearance,
  })
  await context.addInitScript(
    ({ appearance, textSize }) => {
      localStorage.setItem('crosstune.appearance', appearance)
      localStorage.setItem('crosstune.textSize', textSize)
    },
    { appearance: look.appearance, textSize: look.textSize },
  )
  const page = await context.newPage()
  page.on('pageerror', (error) => errors.push(`${url}: ${error.message}`))
  await page.goto(url)
  return { context, page }
}

async function settle(page: Page, density: Density): Promise<void> {
  // The app stamps density from the hover media query, which emulation does not always flip,
  // and a width alone never implies a density.
  const stamped = await page.evaluate(() => document.documentElement.dataset.density)
  if (stamped !== density) {
    await page.evaluate((value) => {
      document.documentElement.dataset.density = value
    }, density)
  }
  await page.evaluate(() => document.fonts.ready)
}

async function openGallery(
  browser: Browser,
  origin: string,
  size: Size,
  density: Density,
  look: Look,
): Promise<Opened> {
  const { context, page } = await open(
    browser,
    `${origin}/gallery?fixture&now=${NOW}`,
    size,
    density,
    look,
  )
  await page.getByRole('heading', { name: 'Component library', level: 1 }).waitFor()
  await settle(page, density)
  return { context, page }
}

async function openApp(
  browser: Browser,
  origin: string,
  { size, density, look = LIGHT, path, sync, signIn }: AppOptions,
): Promise<Opened> {
  const query = signIn ? 'fixture=signin' : `fixture&now=${NOW}${sync ? `&sync=${sync}` : ''}`
  const { context, page } = await open(browser, `${origin}${path}?${query}`, size, density, look)
  return { context, page }
}

const tuneRows = (page: Page) =>
  page.getByRole('grid', { name: copy.catalog.TUNE_LIST }).getByRole('row')
const tunePage = (page: Page) => page.getByRole('main', { name: copy.tunePage.TUNE })

const grid = (page: Page, name: string) => page.getByRole('grid', { name, exact: true })

/** Waits for the grid's first row, then for every image on the page to draw. */
async function gridReady(page: Page, density: Density, name: string): Promise<void> {
  await grid(page, name).getByRole('row').first().waitFor()
  await imagesDrawn(page)
  await settle(page, density)
}

async function imagesDrawn(page: Page): Promise<void> {
  await page.waitForFunction(() =>
    [...document.querySelectorAll('img')].every(
      (image) => image.complete && image.naturalWidth > 0,
    ),
  )
}

// Recordings group into a grid per tune, so a known row is the thing to wait for.
async function recordingsReady(page: Page, density: Density): Promise<void> {
  await page.getByRole('row', { name: new RegExp(RECORDING_LABEL) }).waitFor()
  await settle(page, density)
}

async function catalogReady(page: Page, density: Density): Promise<void> {
  await tuneRows(page).first().waitFor()
  await settle(page, density)
}

/** `scanned` says the tune holds a scan this browser could store, so its thumbnail must draw. */
async function tuneReady(
  page: Page,
  density: Density,
  { scanned = false }: { scanned?: boolean } = {},
): Promise<void> {
  await tunePage(page).getByRole('heading', { level: 1 }).waitFor()
  // On wide the list beside the page reads after the page does. On narrow that list stays
  // mounted, hidden and unrendered, under the page, so only a shown grid counts.
  await page.waitForFunction(() =>
    [...document.querySelectorAll<HTMLElement>('[role=grid]')]
      .filter((grid) => grid.offsetParent !== null)
      .every((grid) => grid.querySelector('[role=row]')),
  )
  // A scan's thumbnail and the sidebar's list counts read after the page does. The fixture
  // has lists, so a sidebar with no list rows has not read yet.
  await page.waitForFunction((withScan) => {
    const sidebar = document.querySelector('nav[aria-label=Sidebar]')
    const lists = [...(sidebar?.querySelectorAll('a[href*="/lists/"]') ?? [])]
    const counted =
      !sidebar || (lists.length > 0 && lists.every((row) => row.querySelector('[data-count]')))
    const images = [...document.querySelectorAll<HTMLImageElement>('[aria-label=Scans] img')]
    const drawn = images.every((image) => image.complete && image.naturalWidth > 0)
    return counted && drawn && (!withScan || images.length > 0)
  }, scanned)
  await settle(page, density)
}

/**
 * Scrolls the element's scrolling column to its end, since the shell, not the page, scrolls.
 * Returns whether there was anything to scroll.
 */
async function scrollToEnd(locator: Locator): Promise<boolean> {
  return locator.evaluate((element) => {
    let column = element.parentElement
    while (column && column.scrollHeight <= column.clientHeight) column = column.parentElement
    column?.scrollTo({ top: column.scrollHeight, behavior: 'instant' })
    return (column?.scrollTop ?? 0) > 0
  })
}

/** Waits until an overlay stops moving, since its entrance is driven from script, not CSS. */
async function still(locator: Locator): Promise<void> {
  await locator.waitFor()
  let last: string | null = null
  for (let tries = 0; tries < 60; tries += 1) {
    const box = JSON.stringify(await locator.boundingBox())
    if (box === last) return
    last = box
    await locator.page().waitForTimeout(80)
  }
}

/** Writes the page once two screenshots in a row match, so a list still filtering or a layout
 * still settling never lands in a shot that a later run would take differently. */
async function shoot(
  page: Page,
  file: string,
  fullPage = false,
  animations: 'disabled' | 'allow' = 'disabled',
): Promise<void> {
  const path = `${OUT}${file}.png`
  let shot = await page.screenshot({ fullPage, animations })
  for (let tries = 0; tries < 20; tries += 1) {
    await page.waitForTimeout(100)
    const next = await page.screenshot({ fullPage, animations })
    if (next.equals(shot)) break
    shot = next
  }
  await writeFile(path, shot)
  console.log(`wrote ${path}`)
}

async function captureGallery(browser: Browser, origin: string): Promise<void> {
  for (const size of SIZES) {
    for (const density of DENSITIES) {
      for (const look of LOOKS) {
        const { context, page } = await openGallery(browser, origin, size, density, look)
        await shoot(page, `${size.name}-${density}-${look.name}`, true)
        await context.close()
      }
    }
  }

  let { context, page } = await openGallery(browser, origin, PHONE, 'touch', LIGHT)
  await page.getByRole('button', { name: 'Part-height sheet' }).click()
  await still(page.getByRole('dialog', { name: 'Sort items' }))
  await shoot(page, '390-touch-light-sheet')
  await context.close()
  ;({ context, page } = await openGallery(browser, origin, PHONE, 'touch', LIGHT))
  await page.getByRole('button', { name: 'Confirm delete' }).click()
  // On touch the confirmation is an action sheet, so its message is the stable thing to find.
  await page.getByText('This removes it for good.').waitFor()
  await shoot(page, '390-touch-light-confirm')
  await context.close()
  ;({ context, page } = await openGallery(browser, origin, DESKTOP, 'pointer', LIGHT))
  await page.getByRole('button', { name: 'Show toast', exact: true }).click()
  await page.getByText('Archived 3 items').waitFor()
  // Opened from the keyboard so the shot also shows the focus ring on a menu item.
  await page.getByRole('button', { name: copy.menu.MORE_ACTIONS }).focus()
  await page.keyboard.press('Enter')
  await page.getByRole('menu').waitFor()
  await shoot(page, '1280-pointer-light-menu-toast')
  await context.close()
}

/** Catalog, catalog with Key D set and the key chooser open, tune page, tune form, sign-in. */
async function captureScreens(
  browser: Browser,
  origin: string,
  size: Size,
  density: Density,
  look: Look,
): Promise<void> {
  const name = `app-${size.name}-${density}-${look.name}`
  let { context, page } = await openApp(browser, origin, { size, density, look, path: '/catalog' })
  await catalogReady(page, density)
  await shoot(page, `${name}-catalog`)

  await page.getByRole('button', { name: /^Key: / }).click()
  await page.getByRole('option', { name: 'D', exact: true }).click()
  await page.getByRole('button', { name: 'Key: D' }).click()
  await still(page.getByRole('option', { name: 'D', exact: true }))
  await shoot(page, `${name}-catalog-key`)
  await context.close()
  ;({ context, page } = await openApp(browser, origin, {
    size,
    density,
    look,
    path: `/catalog/${TUNE}`,
  }))
  await tuneReady(page, density, { scanned: true })
  await shoot(page, `${name}-tune`)
  // The pane bar takes the title once an observer sees the page title leave.
  if (await scrollToEnd(tunePage(page))) {
    await page.locator('[data-pane-title]:not([aria-hidden])', { hasText: TUNE_TITLE }).waitFor()
  }
  await shoot(page, `${name}-tune-end`)

  await tunePage(page).getByRole('button', { name: copy.menu.MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: copy.tuneScreen.EDIT_ALL_DETAILS }).click()
  await page.getByRole('dialog', { name: copy.menu.MORE_ACTIONS }).waitFor({ state: 'detached' })
  await still(page.getByRole('dialog', { name: copy.tuneForm.EDIT_TUNE_TITLE }))
  await settle(page, density)
  await shoot(page, `${name}-form`)
  await context.close()
  ;({ context, page } = await openApp(browser, origin, {
    size,
    density,
    look,
    path: '/',
    signIn: true,
  }))
  await signInFormReady(page)
  await settle(page, density)
  await shoot(page, `${name}-signin`)
  await context.close()
}

/** The sign-in screen has no page heading, so its form's email field marks it drawn. */
async function signInFormReady(page: Page): Promise<void> {
  await page.getByRole('textbox').first().waitFor()
}

/** Every appearance variable the sign-in screen gives Clerk must name a token that resolves. */
async function checkClerkAppearance(browser: Browser, origin: string): Promise<void> {
  const { context, page } = await openApp(browser, origin, {
    size: PHONE,
    density: 'touch',
    path: '/',
    signIn: true,
  })
  await signInFormReady(page)
  const unresolved = await page.evaluate(() => {
    const style = getComputedStyle(document.documentElement)
    const values = [
      ...Object.values(window.__clerkAppearance?.variables ?? {}),
      ...Object.values(window.__clerkAppearance?.elements ?? {}).flatMap(Object.values),
    ]
    return values
      .flatMap((value) => [...String(value).matchAll(/var\((--[\w-]+)\)/g)].map((m) => m[1]!))
      .filter((name) => style.getPropertyValue(name).trim() === '')
  })
  if (unresolved.length) errors.push(`Clerk appearance names unset tokens: ${unresolved}`)
  else console.log('Clerk appearance: every token resolves')
  await context.close()
}

/**
 * Lists, a list page, selection, recordings and their sheets, Settings, stats, and the lyrics
 * and scan viewers, on one frame and look.
 */
async function captureLibrary(
  browser: Browser,
  origin: string,
  size: Size,
  density: Density,
  look: Look,
): Promise<void> {
  const name = `app-${size.name}-${density}-${look.name}`
  const at = (path: string) => openApp(browser, origin, { size, density, look, path })

  let { context, page } = await at('/lists')
  await gridReady(page, density, 'Lists')
  await shoot(page, `${name}-lists`)
  await context.close()
  ;({ context, page } = await at(`/lists/${LIST}`))
  await gridReady(page, density, 'Tunes')
  await shoot(page, `${name}-list`)
  if (density === 'pointer') {
    // A keyboard drag held over its drop target, so the shot shows where the row would land.
    const row = grid(page, 'Tunes').getByRole('row', { name: new RegExp(LIST_TUNE_TITLE) })
    const move = row.getByRole('button', { name: `Move ${LIST_TUNE_TITLE}` })
    await row.focus()
    for (let step = 0; step < 6; step++) {
      if (await move.evaluate((button) => button === document.activeElement)) break
      await page.keyboard.press('ArrowRight')
    }
    await page.keyboard.press('Enter')
    await page.waitForFunction(() =>
      document.activeElement?.getAttribute('aria-label')?.startsWith('Insert '),
    )
    await page.keyboard.press('ArrowUp')
    await page.keyboard.press('ArrowUp')
    await shoot(page, `${name}-list-reorder`)
  }
  await context.close()
  ;({ context, page } = await at('/catalog'))
  await catalogReady(page, density)
  await page.getByRole('button', { name: copy.menu.MORE_ACTIONS }).first().click()
  await page.getByRole('menuitem', { name: copy.catalog.SELECT_TUNES }).click()
  for (const title of SELECTED_TITLES) {
    await tuneRows(page).filter({ hasText: title }).click()
  }
  await page
    .getByText(copy.selection.selectedTitle(SELECTED_TITLES.length), { exact: true })
    .first()
    .waitFor()
  await settle(page, density)
  await shoot(page, `${name}-selecting`)
  await context.close()
  ;({ context, page } = await at('/recordings'))
  await recordingsReady(page, density)
  await shoot(page, `${name}-recordings`)
  // The fixture has no network, so the map's area holds its message.
  await page.getByRole('radio', { name: copy.recordings.MAP_VIEW, exact: true }).click()
  await page.getByText(copy.locationMap.MAP_UNAVAILABLE, { exact: true }).waitFor()
  await settle(page, density)
  await shoot(page, `${name}-recordings-map`)
  await page.getByRole('radio', { name: copy.recordings.LIST_VIEW, exact: true }).click()
  await recordingsReady(page, density)
  await page.getByRole('button', { name: startsWith(copy.filter.FILTERS) }).click()
  await still(page.getByRole('dialog', { name: copy.filter.FILTERS }))
  await shoot(page, `${name}-recordings-filters`)
  await context.close()

  await captureSettings(browser, origin, size, density, look)

  ;({ context, page } = await at(`/catalog/${TUNE}`))
  await tuneReady(page, density, { scanned: true })
  await tunePage(page)
    .getByRole('button', { name: startsWith(copy.tuneScreen.OPEN_LYRICS) })
    .click()
  await still(page.getByRole('dialog', { name: `${TUNE_TITLE} lyrics` }))
  await shoot(page, `${name}-lyrics`)
  await context.close()
  ;({ context, page } = await at(`/catalog/${TUNE}`))
  await tuneReady(page, density, { scanned: true })
  await tunePage(page)
    .getByRole('button', { name: copy.scan.openScanName(0), exact: true })
    .click()
  await still(page.getByRole('dialog', { name: `${TUNE_TITLE} scans` }))
  await imagesDrawn(page)
  await shoot(page, `${name}-scans`)
  await context.close()
}

/**
 * Practice on the fixture's recording, then renaming its unnamed loop, which shows the suggestion
 * chips. Practice draws in the dark scheme in every appearance, so both looks are checked.
 */
async function capturePractice(
  browser: Browser,
  origin: string,
  size: Size,
  density: Density,
  look: Look,
): Promise<void> {
  const name = `app-${size.name}-${density}-${look.name}`
  const { context, page } = await openApp(browser, origin, {
    size,
    density,
    look,
    path: `/catalog/${TUNE}`,
  })
  await tuneReady(page, density, { scanned: true })
  await tunePage(page)
    .getByRole('row', { name: new RegExp(PRACTICE_LABEL) })
    .getByText(PRACTICE_LABEL)
    .first()
    .click()
  const practice = page.locator('[data-practice]')
  await still(practice)
  // The waveform scrolls with the playhead, so the shot is taken paused at the start, the one
  // place every run can stop on.
  const pause = practice.getByRole('button', { name: copy.transport.PAUSE, exact: true })
  if (await pause.isVisible()) await pause.click()
  const waveform = practice.getByRole('slider', { name: copy.practice.WAVEFORM_LABEL, exact: true })
  await waveform.focus()
  await waveform.press('Home')
  await practice.focus()
  await settle(page, density)
  await shoot(page, `${name}-practice`)

  // Loops opens loop editing, whose detail waveform carries the loop name tabs.
  await practice.getByRole('button', { name: copy.playerTool.LOOPS_LABEL, exact: true }).click()
  await practice.locator('[data-practice-waveform]').waitFor()
  const tab = practice.locator(`button[data-name-tab="${UNNAMED_LOOP}"]`)
  for (let step = 0; step < 3 && !(await tab.isVisible()); step++) {
    await practice.getByRole('button', { name: copy.practice.NEXT_LOOP, exact: true }).click()
  }
  await tab.click()
  await practice.getByRole('textbox', { name: copy.practice.LOOP_NAME, exact: true }).waitFor()
  await practice.getByRole('button', { name: 'B part', exact: true }).waitFor()
  await settle(page, density)
  await shoot(page, `${name}-practice-rename`)
  await context.close()
}

/** The page an unknown address lands on. */
async function captureNotFound(
  browser: Browser,
  origin: string,
  size: Size,
  density: Density,
  look: Look,
): Promise<void> {
  const { context, page } = await openApp(browser, origin, {
    size,
    density,
    look,
    path: '/songs/old-link',
  })
  await page.getByRole('heading', { level: 1 }).waitFor()
  await settle(page, density)
  await shoot(page, `app-${size.name}-${density}-${look.name}-not-found`)
  await context.close()
}

/**
 * Quick Find empty and with results, then the shortcut sheet: from `?` on pointer, and from Quick
 * Find's command on touch, where single-key shortcuts do not run. A pending `G` shows nothing,
 * so it has no shot.
 */
async function captureKeyboard(
  browser: Browser,
  origin: string,
  size: Size,
  density: Density,
  look: Look,
): Promise<void> {
  const name = `app-${size.name}-${density}-${look.name}`
  const quickFind = (page: Page) => page.getByRole('dialog', { name: copy.keymap.QUICK_FIND })
  const openQuickFind = async () => {
    const opened = await openApp(browser, origin, { size, density, look, path: '/catalog' })
    await catalogReady(opened.page, density)
    await opened.page.keyboard.press('ControlOrMeta+k')
    await still(quickFind(opened.page))
    await settle(opened.page, density)
    return opened
  }

  let { context, page } = await openQuickFind()
  await shoot(page, `${name}-quick-find`)
  await page.keyboard.type(QUICK_FIND_QUERY)
  await quickFind(page)
    .getByRole('option', { name: new RegExp(TUNE_TITLE) })
    .waitFor()
  await shoot(page, `${name}-quick-find-results`)
  await context.close()

  if (density === 'pointer') {
    ;({ context, page } = await openApp(browser, origin, { size, density, look, path: '/catalog' }))
    await catalogReady(page, density)
    await page.keyboard.press('?')
  } else {
    ;({ context, page } = await openQuickFind())
    await quickFind(page)
      .getByRole('option', { name: startsWith(copy.keymap.SHORTCUTS_TITLE) })
      .click()
  }
  await still(page.getByRole('dialog', { name: copy.keymap.SHORTCUTS_TITLE }))
  await settle(page, density)
  await shoot(page, `${name}-shortcuts`)
  await context.close()
}

/** The Settings root, the Sync and storage page, and stats. */
async function captureSettings(
  browser: Browser,
  origin: string,
  size: Size,
  density: Density,
  look: Look,
): Promise<void> {
  const name = `app-${size.name}-${density}-${look.name}`
  const at = (path: string) => openApp(browser, origin, { size, density, look, path })
  let { context, page } = await at('/settings')
  await gridReady(page, density, 'Settings categories')
  await shoot(page, `${name}-settings`)
  await context.close()
  ;({ context, page } = await at('/settings/sync'))
  await page.getByRole('progressbar', { name: copy.recordings.STORAGE_USED }).waitFor()
  await settle(page, density)
  await shoot(page, `${name}-settings-sync`)
  await context.close()
  ;({ context, page } = await at('/settings/stats'))
  await page.getByRole('heading', { name: 'Activity' }).waitFor()
  await settle(page, density)
  await shoot(page, `${name}-stats`)
  // The shell scrolls, not the page, so the lower blocks take shots of their own.
  const activity = page.getByRole('heading', { name: 'Activity' })
  await activity.evaluate((heading) => heading.scrollIntoView({ block: 'start' }))
  await shoot(page, `${name}-stats-activity`)
  await scrollToEnd(activity)
  await shoot(page, `${name}-stats-end`)
  await context.close()
}

async function captureExtras(browser: Browser, origin: string): Promise<void> {
  for (const { size, density } of APP_FRAMES) {
    await captureSettings(browser, origin, size, density, LARGE)
    await captureScreens(browser, origin, size, density, LARGE)
    await capturePractice(browser, origin, size, density, LARGE)
  }
  let { context, page } = await openApp(browser, origin, {
    size: PHONE,
    density: 'touch',
    path: '/catalog',
  })
  await catalogReady(page, 'touch')
  // The phone's status menu opens from the filter row's Status capsule; the title stays Catalog.
  await page
    .getByRole('group', { name: 'Filter tunes' })
    .getByRole('button', { name: /^Status: / })
    .click()
  await still(page.getByRole('menuitemradio').first())
  await shoot(page, 'app-390-touch-light-status-menu')
  await context.close()
  ;({ context, page } = await openApp(browser, origin, {
    size: SPLIT,
    density: 'touch',
    path: '/catalog',
  }))
  await catalogReady(page, 'touch')
  await page.getByRole('button', { name: startsWith(copy.filter.FILTERS) }).click()
  await still(page.getByRole('dialog'))
  await shoot(page, 'app-820-touch-light-filter-sheet')
  await context.close()
  // A landscape tablet: the wide frame at touch density.
  ;({ context, page } = await openApp(browser, origin, {
    size: { width: 1180, height: 820 },
    density: 'touch',
    path: `/catalog/${TUNE}`,
  }))
  await tuneReady(page, 'touch', { scanned: true })
  await shoot(page, 'app-1180-touch-light-tune')
  await context.close()
  for (const [size, density, sync] of [
    [PHONE, 'touch', 'error'],
    [DESKTOP, 'pointer', 'offline'],
  ] as const) {
    ;({ context, page } = await openApp(browser, origin, { size, density, path: '/catalog', sync }))
    await catalogReady(page, density)
    await shoot(page, `app-${size.name}-${density}-light-sync-${sync}`)
    await context.close()
  }
}

/**
 * Freezes the next view transition as soon as it starts, so a capture can step through it.
 * React starts it through `document.startViewTransition`, which this wraps.
 */
function holdNextTransition(page: Page): Promise<void> {
  return page.evaluate(() => {
    window.__held = null
    const start = document.startViewTransition.bind(document)
    document.startViewTransition = (update) => {
      const transition = start(update)
      transition.ready.then(() => {
        const animations = document
          .getAnimations()
          .filter(
            (a) =>
              a.effect instanceof KeyframeEffect &&
              a.effect.pseudoElement?.startsWith('::view-transition'),
          )
        for (const animation of animations) animation.pause()
        window.__held = animations
      })
      return transition
    }
  })
}

async function stepHeldTransition(page: Page, file: string, fractions: number[]): Promise<void> {
  await page.waitForFunction(() => window.__held !== null)
  const count = await page.evaluate(() => window.__held!.length)
  if (count === 0) errors.push(`${file}: the view transition had no animations`)
  for (const fraction of fractions) {
    await page.evaluate((at) => {
      for (const animation of window.__held!) {
        const { delay = 0, duration } = animation.effect!.getComputedTiming()
        animation.currentTime = delay + Number(duration) * at
      }
    }, fraction)
    await shoot(page, `${file}-${Math.round(fraction * 100)}`, false, 'allow')
  }
  await page.evaluate(() => window.__held!.forEach((animation) => animation.finish()))
}

async function captureTransitions(browser: Browser, origin: string): Promise<void> {
  let { context, page } = await openApp(browser, origin, {
    size: PHONE,
    density: 'touch',
    path: '/catalog',
  })
  await catalogReady(page, 'touch')
  await holdNextTransition(page)
  await tuneRows(page).filter({ hasText: OTHER_TITLE }).click()
  await stepHeldTransition(page, 'app-390-touch-light-push', [0.35, 0.7])
  await context.close()
  ;({ context, page } = await openApp(browser, origin, {
    size: DESKTOP,
    density: 'pointer',
    path: `/catalog/${TUNE}`,
  }))
  await tuneReady(page, 'pointer', { scanned: true })
  await holdNextTransition(page)
  await tuneRows(page).filter({ hasText: OTHER_TITLE }).click()
  await stepHeldTransition(page, 'app-1280-pointer-light-crossfade', [0.35, 0.7])
  await tunePage(page).getByRole('heading', { level: 1, name: OTHER_TITLE }).waitFor()
  await context.close()
  ;({ context, page } = await openApp(browser, origin, {
    size: DESKTOP,
    density: 'pointer',
    path: `/catalog/${OTHER_TUNE}`,
  }))
  await tuneReady(page, 'pointer')
  await shoot(page, 'app-1280-pointer-light-tune-other')
  await context.close()
}

async function captureWebKit(origin: string): Promise<void> {
  const browser = await webkit.launch({ headless: true })
  try {
    let { context, page } = await openApp(browser, origin, {
      size: PHONE,
      density: 'touch',
      path: '/catalog',
    })
    await catalogReady(page, 'touch')
    await shoot(page, 'app-webkit-390-touch-light-catalog')
    await context.close()
    ;({ context, page } = await openApp(browser, origin, {
      size: PHONE,
      density: 'touch',
      path: `/catalog/${TUNE}`,
    }))
    // Playwright's WebKit refuses the fixture's scan, so this pass has none to wait for.
    await tuneReady(page, 'touch')
    await shoot(page, 'app-webkit-390-touch-light-tune')
    await context.close()
  } finally {
    await browser.close()
  }
}

const port = await freePort()
const server = await createServer({
  root: WEB,
  logLevel: 'warn',
  server: { host: '127.0.0.1', port, strictPort: true },
  resolve: { alias: [{ find: /^@clerk\/react$/, replacement: CLERK_STUB }] },
})
let browser: Browser | undefined
try {
  await server.listen()
  const entries = await Promise.all(
    Object.entries(COPY_MODULES).map(async ([key, path]) => [
      key,
      await server.ssrLoadModule(path),
    ]),
  )
  copy = Object.fromEntries(entries) as Copy
  const origin = `http://127.0.0.1:${port}`
  await rm(OUT, { recursive: true, force: true })
  await mkdir(OUT, { recursive: true })
  browser = await chromium.launch({ headless: true })
  await captureGallery(browser, origin)
  for (const { size, density } of APP_FRAMES) {
    for (const look of [LIGHT, DARK]) {
      await captureScreens(browser, origin, size, density, look)
      await captureLibrary(browser, origin, size, density, look)
      await captureKeyboard(browser, origin, size, density, look)
      await capturePractice(browser, origin, size, density, look)
      await captureNotFound(browser, origin, size, density, look)
    }
  }
  await checkClerkAppearance(browser, origin)
  await captureExtras(browser, origin)
  await captureTransitions(browser, origin)
  await captureWebKit(origin)
} finally {
  await browser?.close()
  await server.close()
  if (errors.length) {
    console.error(errors.join('\n'))
    process.exitCode = 1
  }
}
