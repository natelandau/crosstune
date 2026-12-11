import { expect, it, onTestFinished } from 'vitest'
import { page } from 'vitest/browser'
import type { CrosstuneDb } from '../db/schema'
import { SEARCH_TUNES, SELECT_TUNES } from '../features/catalog/catalogCopy'
import { SEARCH_RECORDINGS } from '../features/recordings/recordingsCopy'
import { SELECT_ALL } from '../features/selection/selectionCopy'
import { OFFLINE } from '../sync/labels'
import { DONE } from '../ui/confirmCopy'
import { MORE_ACTIONS } from '../ui/menuCopy'
import { contrastRatio, glyphColor, paintedBackground, compositeOver } from '../test/contrast'
import { openTestDb } from '../test/db'
import { stubSystemDarkForTest } from '../test/scheme'
import { recordingRow, tuneRow, userTuneRow } from '../test/rows'
import { renderApp } from '../test/renderApp'
import { TunerMicContext } from '../features/tuner/useTuner'
import { fakeTunerMic } from '../test/fakeTunerMic'
import { destination } from './destinations'
import { ACCOUNT_BUTTON, PHONE_TABS } from './tabs'

const PHONE = { width: 390, height: 844 }
const SPLIT = { width: 900, height: 800 }
const NARROW_PHONE = { width: 280, height: 640 }
const CATALOG = destination('catalog')

const pad = (n: number) => String(n).padStart(3, '0')

/** Enough tunes for the list to scroll well past the bar. */
async function seedTunes(db: CrosstuneDb, count = 40) {
  const ids = Array.from({ length: count }, (_, i) => pad(i))
  await db.tunes.bulkPut(ids.map((id) => tuneRow(`t${id}`, `Tune ${id}`)))
  await db.user_tunes.bulkPut(ids.map((id) => userTuneRow(`u${id}`, `t${id}`)))
}

/** Waits until the catalog holds all 40 seeded tunes; it mounts only the rows near view. */
const allListed = () =>
  expect.element(page.getByRole('grid')).toHaveAttribute('aria-rowcount', '40')

const listColumn = () => document.querySelector<HTMLElement>('[data-column="list"]')!
const rootBar = () => document.querySelector<HTMLElement>('[data-root-bar]')
const rootBarLocator = () => page.getByCss('[data-root-bar]')
const account = () => page.getByRole('link', { name: ACCOUNT_BUTTON, exact: true })

/**
 * Scrolls the list column and waits until the browser's intersection measurement has seen the
 * title where the scroll put it, as a user's scroll would be seen. The bar's state can read the new
 * position before any measurement does, so it cannot stand in for this.
 */
async function scrollList(top: number) {
  const scroller = listColumn()
  const delivered = new Promise((resolve) =>
    scroller.addEventListener('scroll', resolve, { once: true }),
  )
  scroller.scrollTop = top
  await delivered
  const title = scroller.querySelector('h1')!
  await new Promise<void>((resolve) => {
    const observer = new IntersectionObserver(
      (entries) => {
        const now = Math.round(title.getBoundingClientRect().top)
        if (!entries.some((entry) => Math.round(entry.boundingClientRect.top) === now)) return
        observer.disconnect()
        resolve()
      },
      { root: scroller },
    )
    observer.observe(title)
    onTestFinished(() => observer.disconnect())
  })
}

it('puts the buttons and the account button in a row over the title on each phone root', async () => {
  const { router } = await renderApp({
    path: '/catalog',
    db: openTestDb(),
    frame: PHONE,
    wrap: (app) => (
      <TunerMicContext.Provider value={fakeTunerMic().deps}>{app}</TunerMicContext.Provider>
    ),
  })
  for (const id of PHONE_TABS) {
    const { label, root } = destination(id)
    await router.navigate(root)
    const main = page.getByRole('main', { name: label, exact: true })
    await expect.element(main.getByRole('heading', { level: 1, name: label })).toBeVisible()
    await expect.poll(() => rootBar()?.querySelector('h1')?.textContent).toBe(label)
    const controls = [...rootBar()!.querySelectorAll('[data-root-row] a, [data-root-row] button')]
    expect(controls.at(-1)?.getAttribute('aria-label') ?? controls.at(-1)?.textContent).toBe(
      ACCOUNT_BUTTON,
    )
    const row = rootBar()!.querySelector('[data-root-row]')!.getBoundingClientRect()
    const heading = rootBar()!.querySelector('h1')!.getBoundingClientRect()
    expect(heading.top).toBeGreaterThanOrEqual(row.bottom)
    expect(main.element().querySelector('[data-pane-bar]')).toBeNull()
    expect(main.element().querySelector('[data-column-title]')).toBeNull()
  }
})

it('collapses the title into the pinned row once the list scrolls', async () => {
  const db = openTestDb()
  await seedTunes(db)
  await renderApp({ path: '/catalog', db, frame: PHONE })
  await allListed()
  await expect.poll(rootBar).not.toBeNull()
  await expect.element(rootBarLocator()).toHaveAttribute('data-collapsed', 'false')
  await scrollList(600)
  await expect.element(rootBarLocator()).toHaveAttribute('data-collapsed', 'true')
  const row = () => rootBar()!.querySelector<HTMLElement>('[data-root-row]')!
  await expect
    .poll(() => Math.round(row().getBoundingClientRect().top))
    .toBe(Math.round(listColumn().getBoundingClientRect().top))
  await expect.element(account()).toBeVisible()
  await scrollList(0)
  await expect.element(rootBarLocator()).toHaveAttribute('data-collapsed', 'false')
})

it('starts collapsed when the pane opens scrolled', async () => {
  const db = openTestDb()
  await seedTunes(db)
  await renderApp({ path: '/catalog', db, frame: SPLIT })
  await allListed()
  await scrollList(600)
  // The phone's bar mounts into the pane already scrolled; what it holds on insertion is what
  // paints first.
  const firstState = new Promise<string | null>((resolve) => {
    const observer = new MutationObserver(() => {
      const bar = rootBar()
      if (!bar) return
      observer.disconnect()
      resolve(bar.getAttribute('data-collapsed'))
    })
    observer.observe(listColumn(), { childList: true, subtree: true })
    onTestFinished(() => observer.disconnect())
  })
  await page.viewport(PHONE.width, PHONE.height)
  expect(await firstState).toBe('true')
  await expect.element(rootBarLocator()).toHaveAttribute('data-collapsed', 'true')
})

it('keeps the sync badge beside the small title once collapsed', async () => {
  const db = openTestDb()
  await seedTunes(db)
  await renderApp({ path: '/catalog', db, frame: PHONE, sync: { status: () => 'offline' } })
  await allListed()
  const badge = page.getByTestId('sync-status')
  await expect.element(badge).toHaveTextContent(OFFLINE)
  await scrollList(600)
  await expect.element(rootBarLocator()).toHaveAttribute('data-collapsed', 'true')
  const row = rootBar()!.querySelector<HTMLElement>('[data-root-row]')!
  await expect.poll(() => row.contains(badge.element())).toBe(true)
  const title = [...row.querySelectorAll('span')].find(
    (span) => span.textContent === CATALOG.label,
  )!
  const gap = () =>
    badge.element().getBoundingClientRect().left - title.getBoundingClientRect().right
  await expect.poll(gap).toBeGreaterThanOrEqual(0)
})

it('keeps search pinned under the row', async () => {
  const db = openTestDb()
  await seedTunes(db)
  await renderApp({ path: '/catalog', db, frame: PHONE })
  await allListed()
  await scrollList(600)
  await expect.element(rootBarLocator()).toHaveAttribute('data-collapsed', 'true')
  const search = page.getByRole('searchbox', { name: SEARCH_TUNES })
  const row = rootBar()!.querySelector<HTMLElement>('[data-root-row]')!
  const field = () => search.element().closest('[data-root-search]')!.getBoundingClientRect()
  await expect
    .poll(() => Math.round(field().top))
    .toBe(Math.round(row.getBoundingClientRect().bottom))
  expect(field().bottom).toBeLessThanOrEqual(window.innerHeight)
  await expect.element(search).toBeVisible()
  expect(rootBar()!.contains(search.element())).toBe(true)
})

it('pins the recordings search under the row too', async () => {
  const db = openTestDb()
  await db.recordings.bulkPut(
    Array.from({ length: 30 }, (_, i) => recordingRow(`r${i}`, { label: `Recording ${pad(i)}` })),
  )
  await renderApp({ path: '/recordings', db, frame: PHONE })
  const search = page.getByRole('searchbox', { name: SEARCH_RECORDINGS })
  await expect.element(search).toBeVisible()
  await expect.poll(() => rootBar()?.contains(search.element())).toBe(true)
})

it('replaces the row with the selection controls and keeps search', async () => {
  const db = openTestDb()
  await seedTunes(db, 5)
  await renderApp({ path: '/catalog', db, frame: PHONE })
  await expect.element(page.getByRole('row', { name: /^Tune 004\b/ })).toBeInTheDocument()
  await rootBarLocator().getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: SELECT_TUNES }).click()
  const done = () => rootBarLocator().getByRole('button', { name: DONE, exact: true })
  await expect.element(done()).toBeVisible()
  await expect.element(rootBarLocator().getByRole('button', { name: SELECT_ALL })).toBeVisible()
  await expect.element(account()).not.toBeInTheDocument()
  await expect
    .element(rootBarLocator().getByRole('searchbox', { name: SEARCH_TUNES }))
    .toBeVisible()
  expect(document.querySelectorAll('[data-root-bar]')).toHaveLength(1)
  await done().click()
  await expect
    .element(rootBarLocator().getByRole('heading', { level: 1, name: CATALOG.label }))
    .toBeVisible()
  await expect.element(account()).toBeVisible()
  // The row's small title stays hidden once the bar's fade in ends, while the large one shows.
  await expect.poll(() => document.getAnimations().length).toBe(0)
  const row = rootBar()!.querySelector<HTMLElement>('[data-root-row]')!
  const smallTitle = [...row.querySelectorAll('span')].find(
    (span) => span.textContent === CATALOG.label,
  )!
  expect(getComputedStyle(smallTitle.parentElement!).opacity).toBe('0')
})

it('shows the large title on return from a page pushed over the list', async () => {
  const db = openTestDb()
  await seedTunes(db, 5)
  const { router } = await renderApp({ path: '/catalog', db, frame: PHONE })
  await expect.element(page.getByRole('row', { name: /^Tune 004\b/ })).toBeInTheDocument()
  await router.navigate(`${CATALOG.root}/t004`)
  await expect.poll(() => listColumn().hidden).toBe(true)
  // Long enough for an observer to report the hidden title line.
  await new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)))
  // What the bar holds as the list shows again is what paints first.
  const firstState = new Promise<string | null>((resolve) => {
    const observer = new MutationObserver(() => {
      if (listColumn().hidden) return
      observer.disconnect()
      resolve(rootBar()!.getAttribute('data-collapsed'))
    })
    observer.observe(listColumn(), { attributes: true, attributeFilter: ['hidden'] })
    onTestFinished(() => observer.disconnect())
  })
  await router.navigate(-1)
  expect(await firstState).toBe('false')
})

it('keeps the title and every control inside a 280px phone at the large size', async () => {
  const html = document.documentElement
  html.dataset.textSize = 'large'
  onTestFinished(() => {
    delete html.dataset.textSize
  })
  const db = openTestDb()
  await db.recordings.put(recordingRow('r1', { label: 'Jam recording' }))
  await renderApp({ path: '/recordings', db, frame: NARROW_PHONE, density: 'touch' })
  const title = () => rootBar()!.querySelector<HTMLElement>('h1')!
  await expect.poll(rootBar).not.toBeNull()
  await expect.element(account()).toBeVisible()
  expect(title().getBoundingClientRect().right).toBeLessThanOrEqual(window.innerWidth)
  const box = account().element().getBoundingClientRect()
  expect(box.left).toBeGreaterThanOrEqual(0)
  expect(box.right).toBeLessThanOrEqual(window.innerWidth)
  for (const control of rootBar()!.querySelectorAll('[data-root-row] button')) {
    expect(control.getBoundingClientRect().right).toBeLessThanOrEqual(window.innerWidth)
    // Measured by its content, since a touch tap area reaches past the control by design.
    const right = control.getBoundingClientRect().right
    for (const part of control.querySelectorAll('*')) {
      expect(part.getBoundingClientRect().right).toBeLessThanOrEqual(right + 1)
    }
  }
})

it.each([
  ['the catalog', 'light', '/catalog', false],
  ['the catalog', 'dark', '/catalog', true],
  ['the tuner', 'light', '/tuner', false],
  ['the tuner', 'dark', '/tuner', true],
])('keeps the account initials at 4.5:1 on %s in %s', async (_where, _name, path, dark) => {
  stubSystemDarkForTest(dark)
  await renderApp({
    path,
    db: openTestDb(),
    frame: PHONE,
    wrap: (app) => (
      <TunerMicContext.Provider value={fakeTunerMic().deps}>{app}</TunerMicContext.Provider>
    ),
  })
  await expect.poll(() => document.documentElement.dataset.scheme).toBe(dark ? 'dark' : 'light')
  await expect.element(account()).toBeVisible()
  const disc = account().element().querySelector('span')!
  // The disc eases into the scheme's colors, so measure once the transition has run.
  await expect.poll(() => disc.getAnimations().length).toBe(0)
  const background = paintedBackground(account().element())
  expect(
    contrastRatio(
      glyphColor(disc),
      compositeOver(getComputedStyle(disc).backgroundColor, background),
    ),
  ).toBeGreaterThanOrEqual(4.5)
})
