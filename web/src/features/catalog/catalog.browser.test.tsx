import { page, userEvent } from 'vitest/browser'
import { afterEach, expect, it, onTestFinished, vi } from 'vitest'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { setInstruments } from '../../commands/settings'
import { createTune } from '../../commands/tunes'
import { STATUS_LABELS } from '../../constants'
import type { CrosstuneDb } from '../../db/schema'
import {
  ADD_TUNE,
  NO_TUNES_HINT,
  NO_TUNES_TITLE,
  SEARCH_TUNES,
  SHOW_ARCHIVED,
  addTypedTitleLabel,
  hiddenMatchText,
  openTuneName,
  TUNE_LIST,
  SELECT_TUNES,
} from './catalogCopy'
import { getMeta } from '../../db/meta'
import { META_CATALOG_FILTERS, normalizeFilters, tuneCountLabel } from './filters'
import { CATALOG_SORT_OPTIONS } from './catalogSort'
import { setCatalogSort } from './useCatalogSort'
import { IMPORT_TUNES } from '../import/importCopy'
import { countTunes } from '../../text/format'
import { selectedTitle } from '../selection/selectionCopy'
import { ARCHIVE, ARCHIVED } from '../tune/archiveLabels'
import {
  deleteTunesAction,
  deleteTunesCopy,
  deleteTunesWithRecordingsAction,
  deleteTuneTitle,
} from '../tune/deleteTuneMessage'
import { EDIT_TUNE } from '../tune/tuneScreenCopy'
import { clearFresh } from '../tune/freshTune'
import { NEW_TUNE_PATH, tuneHomePath } from '../../layout/tuneHome'
import { openTestDb } from '../../test/db'
import { holdMotionClock, motionFrames } from '../../test/motionClock'
import { isRowMoving } from '../../test/rowMotion'
import { recordingRow, tuneRow, userTuneRow } from '../../test/rows'
import { trackViewTransitions } from '../../test/viewTransitions'
import { ANY, FILTERS } from '../../ui/filterCopy'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { CLEAR_SEARCH } from '../../ui/searchCopy'
import { SORT, sortControlName } from '../../ui/sortCopy'
import { TUNE } from '../tune/tunePageCopy'
import { destination } from '../../layout/destinations'
import { COLUMN_WIDTH } from '../../layout/Columns'
import { renderApp } from '../../test/renderApp'
import { act } from '@testing-library/react'
import { WALKTHROUGH_MOTION } from '../../theme/motion'
import type { TuneFormLauncher } from '../tune/formLauncher'
import { DELETE } from '../../ui/Confirm'

import { FILTER_ROW } from './CatalogFilterRow'
import { STATUS_SCOPE, statusControlLabel } from './scope'
import { SIDEBAR } from '../../app/Sidebar'

// A search create marks its tune fresh for the page that opens.
afterEach(clearFresh)

const PHONE = { width: 390, height: 844 }
const WIDE = { width: 1280, height: 800 }

const CATALOG = destination('catalog').label

interface Seeded {
  ids: Record<string, string>
}

/** Four visible tunes, out of title order, and one archived. */
async function seed(db: CrosstuneDb): Promise<Seeded> {
  const ids: Record<string, string> = {}
  const add = async (
    title: string,
    tune: Parameters<typeof createTune>[1] = { title, composer_names: [] },
    status: 'known' | 'learning' | 'want_to_learn' = 'known',
  ) => {
    ids[title] = (
      await createTune(db, { ...tune, title }, { learned_from_names: [], status })
    ).tuneId
  }
  await add("Soldier's Joy", { composer_names: [], title: '', key: 'D', modes: ['major'] })
  await add(
    'Cluck Old Hen',
    { composer_names: [], title: '', key: 'A', modes: ['dorian'] },
    'learning',
  )
  await add('Angeline the Baker', { composer_names: [], title: '', key: 'D' }, 'want_to_learn')
  await add('Forked Deer', { composer_names: [], title: '', key: 'D' })
  await add('Old Joe Clark', { composer_names: [], title: '', key: 'A', modes: ['mixolydian'] })
  await db.user_tunes
    .where('tune_id')
    .equals(ids['Old Joe Clark']!)
    .modify({ archived_at: '2026-01-01T00:00:00.000Z' })
  return { ids }
}

function spyLauncher() {
  return { open: vi.fn<TuneFormLauncher['open']>() }
}

async function mount(
  db: CrosstuneDb,
  {
    path = '/catalog',
    frame = PHONE,
    density = 'pointer' as 'pointer' | 'touch',
    wrap,
  }: {
    path?: string
    frame?: { width: number; height: number }
    density?: 'pointer' | 'touch'
    wrap?: Parameters<typeof renderApp>[0]['wrap']
  } = {},
) {
  const launcher = spyLauncher()
  const app = await renderApp({
    path,
    db,
    frame,
    density,
    launcher,
    wrap,
  })
  return { ...app, launcher }
}

// A plain string with quotes in it does not survive the text locator's own quoting.
const literally = (text: string) => new RegExp(text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'))

const tunes = () => page.getByRole('grid', { name: TUNE_LIST })
const row = (title: string) => tunes().getByRole('row', { name: new RegExp(title) })
const rowTitles = () =>
  tunes()
    .getByRole('row')
    .elements()
    .map((e) => e.querySelector('[data-row-title]')?.textContent)
/** Whether every row has finished sliding or fading into its place. */
const rowsSettled = () => !tunes().getByRole('row').elements().some(isRowMoving)
const search = () => page.getByRole('searchbox', { name: SEARCH_TUNES })
/** The search under a tune page, which covers the list on phone. */
const coveredSearch = () => page.getByRole('searchbox', { name: SEARCH_TUNES, includeHidden: true })
const tunePage = () => page.getByRole('main', { name: TUNE })
const title = () => page.getByRole('heading', { level: 1 })

it('lists tunes in title order with their key pills', async () => {
  const db = openTestDb()
  await seed(db)
  await mount(db)
  await expect.element(row('Soldier')).toBeVisible()
  await expect
    .poll(rowTitles)
    .toEqual(['Angeline the Baker', 'Cluck Old Hen', 'Forked Deer', "Soldier's Joy"])
  await expect.element(row('Cluck Old Hen').getByText('A dor', { exact: true })).toBeVisible()
  await expect.element(row('Forked Deer').getByText('D', { exact: true })).toBeVisible()
  await expect.element(page.getByText(countTunes(4), { exact: true })).toBeVisible()
})

it('opens a tune beside the list on wide', async () => {
  const db = openTestDb()
  const { ids } = await seed(db)
  const { router } = await mount(db, { frame: WIDE })
  await row('Forked Deer').click()
  await expect.element(tunePage()).toBeVisible()
  await expect.element(tunes()).toBeVisible()
  expect(router.state.location.pathname).toBe(`/catalog/${ids['Forked Deer']}`)
  await expect.element(row('Forked Deer')).toHaveAttribute('aria-selected', 'true')
})

it('keeps a tune open when its row is clicked again on wide', async () => {
  const db = openTestDb()
  const { ids } = await seed(db)
  const { router } = await mount(db, { frame: WIDE })
  await row('Forked Deer').click()
  await expect.element(tunePage()).toBeVisible()
  await row('Forked Deer').click()
  await expect.element(row('Forked Deer')).toHaveAttribute('aria-selected', 'true')
  await expect.element(tunePage()).toBeVisible()
  // The next tune replaces this one, and one step back is the list, so the second click left
  // no entry of its own.
  await userEvent.keyboard('{ArrowDown}')
  await expect.poll(() => router.state.location.pathname).toBe(`/catalog/${ids["Soldier's Joy"]}`)
  await router.navigate(-1)
  await expect.poll(() => router.state.location.pathname).toBe('/catalog')
})

it('pushes a tune on the phone', async () => {
  const db = openTestDb()
  const { ids } = await seed(db)
  const { router } = await mount(db)
  await row('Forked Deer').click()
  await expect.element(tunePage()).toBeVisible()
  await expect.element(tunes()).not.toBeInTheDocument()
  expect(router.state.location.pathname).toBe(`/catalog/${ids['Forked Deer']}`)
  expect(router.state.historyAction).toBe('PUSH')
})

it('walks the rows with the arrows on wide, and the page follows without filling history', async () => {
  const db = openTestDb()
  const { ids } = await seed(db)
  const { router } = await mount(db, { frame: WIDE })
  await row('Angeline').click()
  await expect
    .poll(() => router.state.location.pathname)
    .toBe(`/catalog/${ids['Angeline the Baker']}`)
  expect(router.state.historyAction).toBe('PUSH')
  // Selection follows the arrows only once a tune is open, and the router moves before React
  // commits the open page, so each key waits for the committed row before the next.
  await expect.element(row('Angeline')).toHaveAttribute('aria-selected', 'true')
  await expect.element(row('Angeline')).toHaveFocus()
  await userEvent.keyboard('{ArrowDown}')
  await expect.poll(() => router.state.location.pathname).toBe(`/catalog/${ids['Cluck Old Hen']}`)
  await expect.element(row('Cluck Old Hen')).toHaveAttribute('aria-selected', 'true')
  await expect.element(row('Cluck Old Hen')).toHaveFocus()
  await userEvent.keyboard('{ArrowDown}')
  await expect.poll(() => router.state.location.pathname).toBe(`/catalog/${ids['Forked Deer']}`)
  expect(router.state.historyAction).toBe('REPLACE')
  await expect.element(row('Forked Deer')).toHaveAttribute('aria-selected', 'true')
  await expect.element(row('Forked Deer')).toHaveFocus()
  await router.navigate(-1)
  await expect.poll(() => router.state.location.pathname).toBe('/catalog')
})

const statusCapsule = (status: Parameters<typeof statusControlLabel>[0]) =>
  page
    .getByRole('group', { name: FILTER_ROW })
    .getByRole('button', { name: statusControlLabel(status), exact: true })

it('sets the status from the phone capsule under a title that stays Catalog', async () => {
  const db = openTestDb()
  await seed(db)
  const first = await mount(db)
  await expect.element(title()).toHaveTextContent(CATALOG)
  await expect.element(title().getByRole('button')).not.toBeInTheDocument()
  await statusCapsule('all').click()
  const learning = page.getByRole('menuitemradio', { name: STATUS_LABELS.learning, exact: true })
  await expect.element(learning).toHaveAccessibleDescription(countTunes(1))
  await expect
    .element(page.getByRole('menuitemradio', { name: ANY, exact: true }))
    .toHaveAttribute('aria-checked', 'true')
  await learning.click()
  await expect.poll(rowTitles).toEqual(['Cluck Old Hen'])
  await expect.element(statusCapsule('learning')).toHaveAttribute('data-set')
  await expect.element(title()).toHaveTextContent(CATALOG)
  await expect
    .poll(async () => normalizeFilters(await getMeta(db, META_CATALOG_FILTERS, null)).status)
    .toBe('learning')
  first.unmount()

  const phone = await mount(db)
  await expect.element(statusCapsule('learning')).toHaveAttribute('data-set')
  phone.unmount()

  await mount(db, { frame: WIDE })
  await expect
    .element(
      page
        .getByRole('navigation', { name: SIDEBAR })
        .getByRole('button', { name: STATUS_LABELS.learning, exact: true }),
    )
    .toHaveAttribute('aria-current', 'page')
  await expect.element(title()).toHaveTextContent(CATALOG)
})

it("shares one status between the phone's capsule and the sidebar", async () => {
  const db = openTestDb()
  await seed(db)
  const phone = await mount(db)
  await statusCapsule('all').click()
  await page.getByRole('menuitemradio', { name: STATUS_LABELS.known, exact: true }).click()
  await expect.element(statusCapsule('known')).toHaveAttribute('data-set')
  phone.unmount()

  await mount(db, { frame: WIDE })
  const sidebar = page.getByRole('navigation', { name: SIDEBAR })
  await expect
    .element(sidebar.getByRole('button', { name: STATUS_LABELS.known, exact: true }))
    .toHaveAttribute('aria-current', 'page')
  await sidebar.getByRole('button', { name: STATUS_LABELS.want_to_learn, exact: true }).click()
  await expect.poll(rowTitles).toEqual(['Angeline the Baker'])
  await expect.element(page.getByRole('group', { name: FILTER_ROW })).toBeVisible()
  await expect.element(statusCapsule('want_to_learn')).not.toBeInTheDocument()
})

it('sets the status from the phone capsule through an action sheet on touch', async () => {
  const db = openTestDb()
  await seed(db)
  await mount(db, { density: 'touch' })
  await statusCapsule('all').click()
  const sheet = page.getByRole('dialog', { name: STATUS_SCOPE })
  await expect.element(sheet).toBeVisible()
  await expect
    .element(sheet.getByRole('menuitemradio', { name: ANY, exact: true }))
    .toHaveAttribute('aria-checked', 'true')
  await sheet.getByRole('menuitemradio', { name: STATUS_LABELS.learning, exact: true }).click()
  await expect.poll(rowTitles).toEqual(['Cluck Old Hen'])
  // It opens again on the status chosen, not the first.
  await statusCapsule('learning').click()
  await expect
    .element(sheet.getByRole('menuitemradio', { name: STATUS_LABELS.learning, exact: true }))
    .toHaveFocus()
})

it('never opens a tune when Tab moves into the list on wide', async () => {
  const db = openTestDb()
  const { ids } = await seed(db)
  const { router } = await mount(db, { frame: WIDE })
  await expect.element(row('Angeline')).toBeVisible()
  // The filter row's last control sits just before the sort button and the rows.
  page.getByRole('button', { name: FILTERS, exact: true }).element().focus()
  await userEvent.keyboard('{Tab}{Tab}')
  await expect.element(row('Angeline')).toHaveFocus()
  expect(router.state.location.pathname).toBe('/catalog')
  page.getByRole('separator', { name: COLUMN_WIDTH }).element().focus()
  await userEvent.keyboard('{Shift>}{Tab}{/Shift}')
  await expect.element(tunes().getByRole('row').first()).toHaveFocus()
  expect(router.state.location.pathname).toBe('/catalog')
  row('Angeline').element().focus()
  await userEvent.keyboard('{Enter}')
  await expect
    .poll(() => router.state.location.pathname)
    .toBe(`/catalog/${ids['Angeline the Baker']}`)
  await expect.element(row('Angeline')).toHaveAttribute('aria-selected', 'true')
  await userEvent.keyboard('{ArrowDown}')
  await expect.poll(() => router.state.location.pathname).toBe(`/catalog/${ids['Cluck Old Hen']}`)
  expect(router.state.historyAction).toBe('REPLACE')
})

it('walks two rows on two quick arrow presses on wide', async () => {
  const db = openTestDb()
  const { ids } = await seed(db)
  const { router } = await mount(db, { frame: WIDE })
  await expect.element(row('Angeline')).toBeVisible()
  row('Angeline').element().focus()
  const transitions = trackViewTransitions()
  await userEvent.keyboard('{Enter}')
  await expect.element(row('Angeline')).toHaveAttribute('aria-selected', 'true')
  await transitions.finished()
  // React holds every commit while a view transition runs, so a keyboard pick starts none.
  const opened = transitions.started.length
  await userEvent.keyboard('{ArrowDown}{ArrowDown}')
  await expect.poll(() => router.state.location.pathname).toBe(`/catalog/${ids['Forked Deer']}`)
  await expect
    .element(tunePage().getByRole('heading', { level: 1 }))
    .toHaveTextContent('Forked Deer')
  expect(transitions.started).toHaveLength(opened)
})

it('announces a new count when the scope changes, never while typing', async () => {
  const db = openTestDb()
  await seed(db)
  await mount(db)
  const live = () =>
    document.querySelector('[data-column="list"] p[aria-live="polite"]')?.textContent
  await expect.element(row('Soldier')).toBeVisible()
  expect(live()).toBe('')
  await search().fill('o')
  await expect.poll(() => rowTitles().length).toBeLessThan(4)
  expect(live()).toBe('')
  await search().fill('')
  await statusCapsule('all').click()
  await page.getByRole('menuitemradio', { name: STATUS_LABELS.learning, exact: true }).click()
  await expect.poll(live).toBe(tuneCountLabel(1, 4))
})

it('adds a tune by the typed title on Enter when nothing matches', async () => {
  const db = openTestDb()
  await seed(db)
  const { launcher, router } = await mount(db)
  await search().fill('Sally Goodin')
  await userEvent.keyboard('{Enter}')
  await expect.poll(() => db.tunes.where('title').equals('Sally Goodin').count()).toBe(1)
  const [tune] = await db.tunes.where('title').equals('Sally Goodin').toArray()
  await expect.poll(() => router.state.location.pathname).toBe(`/catalog/${tune!.id}`)
  await expect.element(coveredSearch()).toHaveValue('')
  expect(launcher.open).not.toHaveBeenCalled()
})

it('names an exact match the archived setting hides, opens it from Open, and on Enter', async () => {
  const db = openTestDb()
  const { ids } = await seed(db)
  const { router } = await mount(db)
  await search().fill('Old Joe Clark')
  const outcome = {
    entry: { tune: { title: 'Old Joe Clark' } },
    reason: 'archived',
  } as Parameters<typeof hiddenMatchText>[0]
  await expect.element(page.getByText(literally(hiddenMatchText(outcome)))).toBeVisible()
  const transitions = trackViewTransitions()
  await page.getByRole('link', { name: openTuneName('Old Joe Clark') }).click()
  await expect.poll(() => router.state.location.pathname).toBe(`/catalog/${ids['Old Joe Clark']}`)
  // The page pushes in by a view transition, and React holds the next navigation until it
  // ends, so the catalog the search types into is back only after that.
  await expect.element(tunePage().getByRole('heading', { level: 1 })).toBeVisible()
  await transitions.finished()

  await router.navigate('/catalog')
  await search().fill('Old Joe Clark')
  await userEvent.keyboard('{Enter}')
  await expect.poll(() => router.state.location.pathname).toBe(`/catalog/${ids['Old Joe Clark']}`)
})

it('offers to add the typed title under the results', async () => {
  const db = openTestDb()
  await seed(db)
  const { launcher } = await mount(db)
  await search().fill('Joy')
  await expect.poll(rowTitles).toEqual(["Soldier's Joy"])
  // The row slides up into place over the offer below it, and takes a press it slides under.
  await expect.poll(rowsSettled).toBe(true)
  const offer = page.getByRole('button', {
    name: addTypedTitleLabel({ kind: 'create', title: 'Joy', another: false }),
  })
  await offer.click()
  await expect.poll(() => db.tunes.where('title').equals('Joy').count()).toBe(1)
  await expect.element(coveredSearch()).toHaveValue('')
  expect(launcher.open).not.toHaveBeenCalled()
})

it(`adds a tune by the title from the empty state's Add`, async () => {
  const db = openTestDb()
  await createTune(
    db,
    { composer_names: [], title: 'Forked Deer' },
    { learned_from_names: [], status: 'known' },
  )
  const { launcher } = await mount(db)
  await search().fill("Soldier's Joy")
  await page
    .getByRole('button', {
      name: addTypedTitleLabel({ kind: 'create', title: "Soldier's Joy", another: false }),
    })
    .click()
  await expect.poll(() => db.tunes.where('title').equals("Soldier's Joy").count()).toBe(1)
  expect(launcher.open).not.toHaveBeenCalled()
})

it('opens the new tune page from Add', async () => {
  const db = openTestDb()
  await seed(db)
  const { router } = await mount(db)
  await page.getByRole('button', { name: ADD_TUNE }).click()
  await expect.poll(() => router.state.location.pathname).toBe(NEW_TUNE_PATH)
})

it('invites the first tune into an empty catalog', async () => {
  const { router } = await mount(openTestDb())
  await expect.element(page.getByRole('heading', { name: NO_TUNES_TITLE })).toBeVisible()
  await expect.element(page.getByText(NO_TUNES_HINT)).toBeVisible()
  const main = page.getByRole('main', { name: CATALOG })
  await main.getByRole('button', { name: ADD_TUNE }).last().click()
  await expect.poll(() => router.state.location.pathname).toBe(NEW_TUNE_PATH)
})

const placeholderRows = () => document.querySelectorAll('[data-placeholder-row]').length

it('draws tune placeholder rows only while the catalog holds no tunes', async () => {
  const db = openTestDb()
  const { unmount } = await mount(db)
  await expect.element(page.getByRole('heading', { name: NO_TUNES_TITLE })).toBeVisible()
  await expect.poll(placeholderRows).toBeGreaterThan(0)
  unmount()
  await seed(db)
  await mount(db)
  await search().fill('Sally Goodin')
  await expect.element(page.getByRole('heading', { name: /Sally Goodin/ })).toBeVisible()
  expect(placeholderRows()).toBe(0)
})

it('shows the first tune, ready to open, while the empty catalog leaves', async () => {
  const db = openTestDb()
  const { router } = await mount(db)
  // Hidden from assistive technology while it leaves, so the locator includes hidden headings.
  const heading = page.getByRole('heading', { name: NO_TUNES_TITLE, includeHidden: true })
  await expect.element(heading).toHaveStyle({ opacity: '1' })
  holdMotionClock()
  await createTune(
    db,
    { composer_names: [], title: 'Forked Deer' },
    { learned_from_names: [], status: 'known' },
  )
  // Each read moves Motion's clock a frame, until the exit has begun fading the title.
  await expect
    .poll(() => {
      motionFrames(16)
      return Number(getComputedStyle(heading.element()).opacity)
    })
    .toBeLessThan(1)
  expect(heading.elements()).toHaveLength(1)
  await row('Forked Deer').click()
  await expect.poll(() => router.state.location.pathname).toMatch(/^\/catalog\/.+/)
  await act(async () => motionFrames(WALKTHROUGH_MOTION.departure * 1000 + 100))
  await expect.element(heading).not.toBeInTheDocument()
})

it('offers import in an empty catalog', async () => {
  const db = openTestDb()
  const analytics = recordingAnalytics()
  const { unmount } = await mount(db, {
    wrap: (app) => <AnalyticsProvider client={analytics}>{app}</AnalyticsProvider>,
  })
  const main = page.getByRole('main', { name: CATALOG })
  const offer = main.getByRole('button', { name: IMPORT_TUNES })
  await expect.element(offer).toBeVisible()
  await offer.click()
  await expect.element(page.getByRole('dialog', { name: IMPORT_TUNES })).toBeVisible()
  await expect
    .poll(() => analytics.sends().filter((send) => send.name === 'import_started'))
    .toEqual([{ name: 'import_started', props: { entry: 'empty_catalog' } }])
  await unmount()
  await seed(db)
  await mount(db)
  await expect.element(tunes()).toBeVisible()
  await expect.element(page.getByRole('button', { name: IMPORT_TUNES })).not.toBeInTheDocument()
})

it('hides archived tunes until Show archived, then dims them', async () => {
  const db = openTestDb()
  await seed(db)
  await mount(db)
  await expect.element(row('Soldier')).toBeVisible()
  await expect.element(row('Old Joe Clark')).not.toBeInTheDocument()
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  const show = page.getByRole('menuitemcheckbox', { name: SHOW_ARCHIVED })
  await expect.element(show).toHaveAttribute('aria-checked', 'false')
  await show.click()
  await expect.element(row('Old Joe Clark')).toBeVisible()
  await expect.element(row('Old Joe Clark')).toHaveAccessibleName(new RegExp(ARCHIVED))
  await expect.element(row('Old Joe Clark')).toHaveAttribute('data-dimmed')
  const archivedRow = row('Old Joe Clark')
  await expect.element(archivedRow.getByText(ARCHIVED, { exact: true })).toBeVisible()
  // Spoken once, though the row now shows it apart from the detail line.
  expect(archivedRow.element().getAttribute('aria-label')!.split(ARCHIVED)).toHaveLength(2)
  await expect.element(row('Forked Deer').getByText(ARCHIVED)).not.toBeInTheDocument()
  await expect.element(row('Forked Deer')).not.toHaveAttribute('data-dimmed')
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await expect
    .element(page.getByRole('menuitemcheckbox', { name: SHOW_ARCHIVED }))
    .toHaveAttribute('aria-checked', 'true')
})

it('holds Select tunes in More, which starts selecting', async () => {
  const db = openTestDb()
  await seed(db)
  await mount(db)
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: SELECT_TUNES }).click()
  await expect.element(page.getByText(selectedTitle(0), { exact: true })).toBeVisible()
})

it("a catalog row's Edit opens the tune page", async () => {
  const db = openTestDb()
  const { ids } = await seed(db)
  const { launcher, router } = await mount(db)
  await row('Forked Deer').click({ button: 'right' })
  await page.getByRole('menuitem', { name: EDIT_TUNE }).click()
  await expect.poll(() => router.state.location.pathname).toBe(tuneHomePath(ids['Forked Deer']))
  expect(launcher.open).not.toHaveBeenCalled()
})

it('archives and deletes a tune from its row', async () => {
  const db = openTestDb()
  const { ids } = await seed(db)
  await mount(db)
  await row('Forked Deer').click({ button: 'right' })
  await page.getByRole('menuitem', { name: ARCHIVE }).click()
  await expect.element(row('Forked Deer')).not.toBeInTheDocument()

  await row('Cluck Old Hen').click({ button: 'right' })
  await page.getByRole('menuitem', { name: DELETE }).click()
  const alert = page.getByRole('alertdialog', { name: deleteTuneTitle('Cluck Old Hen') })
  await expect.element(alert).toHaveAccessibleDescription(deleteTunesCopy(1, []).message)
  await alert.getByRole('button', { name: DELETE }).click()
  await expect.element(row('Cluck Old Hen')).not.toBeInTheDocument()
  await expect
    .poll(() => db.tunes.get(ids['Cluck Old Hen']!).then((t) => t?.deleted_at))
    .toBeTruthy()
})

it.each([false, true])(
  "deletes a tune's recordings only when the musician checks the box: %s",
  async (chosen) => {
    const db = openTestDb()
    const { ids } = await seed(db)
    const tuneId = ids['Cluck Old Hen']!
    await db.recordings.bulkPut([
      recordingRow('rec-1', { tune_id: tuneId }),
      recordingRow('rec-2', { tune_id: tuneId, position: 1 }),
    ])
    await mount(db)
    await row('Cluck Old Hen').click({ button: 'right' })
    await page.getByRole('menuitem', { name: DELETE }).click()
    const alert = page.getByRole('alertdialog', { name: deleteTuneTitle('Cluck Old Hen') })
    const box = alert.getByRole('checkbox')
    await expect.element(box).not.toBeChecked()
    if (chosen) {
      // The drawn mark lies over the native input, so the press lands on the label around both.
      await page.elementLocator(box.element().closest('label')!).click()
      await expect.element(box).toBeChecked()
    }
    const action = chosen ? deleteTunesWithRecordingsAction(1, 2) : deleteTunesAction(1)
    await alert.getByRole('button', { name: action, exact: true }).click()

    await expect.poll(() => db.tunes.get(tuneId).then((t) => t?.deleted_at)).toBeTruthy()
    for (const id of ['rec-1', 'rec-2']) {
      await expect
        .poll(() => db.recordings.get(id))
        .toMatchObject(
          chosen ? { deleted_at: expect.any(String) } : { tune_id: null, deleted_at: null },
        )
    }
  },
)

it('walks back to the list when the open tune is deleted from its row on wide', async () => {
  const db = openTestDb()
  await seed(db)
  const { router } = await mount(db, { frame: WIDE })
  const listKey = router.state.location.key
  await row('Forked Deer').click()
  await expect.element(tunePage()).toBeVisible()
  await row('Forked Deer').click({ button: 'right' })
  await page.getByRole('menuitem', { name: DELETE }).click()
  await page
    .getByRole('alertdialog', { name: deleteTuneTitle('Forked Deer') })
    .getByRole('button', { name: DELETE })
    .click()
  await expect.poll(() => router.state.location.pathname).toBe('/catalog')
  // Back to the entry the list was first shown in, so no second list entry sits behind it.
  expect(router.state.historyAction).toBe('POP')
  expect(router.state.location.key).toBe(listKey)
})

it('reverses the order from the sort menu', async () => {
  // The sort is kept per device in memory as well as in storage, so it is put back.
  onTestFinished(() => setCatalogSort({ sort: 'title', descending: false }))
  const db = openTestDb()
  await seed(db)
  await mount(db)
  const byTitle = { sort: 'title', descending: false } as const
  const sort = page.getByRole('button', { name: sortControlName(CATALOG_SORT_OPTIONS, byTitle) })
  await sort.click()
  await expect.element(page.getByRole('menu', { name: SORT })).toBeVisible()
  await page
    .getByRole('menuitemradio', { name: CATALOG_SORT_OPTIONS.labels.title, exact: true })
    .click()
  await expect
    .element(
      page.getByRole('button', {
        name: sortControlName(CATALOG_SORT_OPTIONS, { ...byTitle, descending: true }),
      }),
    )
    .toBeVisible()
  await expect
    .poll(rowTitles)
    .toEqual(["Soldier's Joy", 'Forked Deer', 'Cluck Old Hen', 'Angeline the Baker'])
})

it('shows Clear search only while the field has focus', async () => {
  const db = openTestDb()
  await seed(db)
  await mount(db)
  await search().fill('Joy')
  await expect.element(page.getByRole('button', { name: CLEAR_SEARCH })).toBeVisible()
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await userEvent.keyboard('{Escape}')
  await expect.element(page.getByRole('button', { name: CLEAR_SEARCH })).not.toBeInTheDocument()
  await search().click()
  await page.getByRole('button', { name: CLEAR_SEARCH }).click()
  await expect.element(search()).toHaveValue('')
})

it('gives a title its full width in the default wide column while actions rest', async () => {
  const db = openTestDb()
  await createTune(
    db,
    { composer_names: [], title: 'Billy in the Lowground', key: 'C' },
    { learned_from_names: [], status: 'learning' },
  )
  await mount(db, { frame: WIDE })
  const title = () => row('Billy in the Lowground').element().querySelector('[data-row-title]')!
  await expect.element(row('Billy in the Lowground')).toBeVisible()
  await document.fonts.ready
  await expect.poll(() => title().scrollWidth <= title().clientWidth).toBe(true)
})

it('shows a row tuning whole or not at all on pointer', async () => {
  const db = openTestDb()
  await setInstruments(db, 'user_1', ['violin', 'five_string_banjo'])
  await createTune(
    db,
    {
      composer_names: [],
      title: 'Duck River',
      key: 'A',
      tunings: { violin: { tuning: 'Cross A (AEAE)' } },
    },
    { learned_from_names: [], status: 'want_to_learn' },
  )
  await createTune(
    db,
    {
      composer_names: [],
      title: 'Cluck Old Hen',
      key: 'A',
      modes: ['dorian'],
      tunings: {
        violin: { tuning: 'Cross A (AEAE)' },
        five_string_banjo: { tuning: 'Sawmill (gDGCD)' },
      },
    },
    { learned_from_names: [], status: 'learning' },
  )
  await mount(db, { frame: WIDE })
  const detail = (title: string) => row(title).element().querySelector('[data-row-detail]')
  const fit = (title: string) => () => {
    const element = detail(title)
    if (!element) return 'missing'
    const line = element.closest('[data-row-line]')!.getBoundingClientRect()
    const box = element.getBoundingClientRect()
    if (box.top >= line.bottom) return 'hidden'
    return box.bottom <= line.bottom && box.right <= line.right + 0.5 ? 'whole' : 'fragment'
  }
  // A short tuning fits beside a short title, so it must show.
  await expect.poll(fit('Duck River')).toBe('whole')
  await expect.poll(fit('Cluck Old Hen')).toMatch(/^(whole|hidden)$/)
})

/** `count` tunes titled in order, "Tune 000" first. */
async function seedMany(db: CrosstuneDb, count: number): Promise<void> {
  const ids = Array.from({ length: count }, (_, i) => String(i).padStart(3, '0'))
  await db.tunes.bulkPut(ids.map((id) => tuneRow(`t${id}`, `Tune ${id}`)))
  await db.user_tunes.bulkPut(ids.map((id) => userTuneRow(`u${id}`, `t${id}`)))
}

const MANY = 200

/**
 * Waits until the list has measured its rows, so a scroll lands where it would for a person.
 * Resolves to the height every row in these lists has.
 */
async function settled(): Promise<number> {
  const rowPx = row('Tune 000').element().getBoundingClientRect().height
  await expect.poll(() => tunes().element().clientHeight).toBe(Math.round(MANY * rowPx))
  return rowPx
}

it('mounts only the rows near the window in a long catalog', async () => {
  const db = openTestDb()
  await seedMany(db, MANY)
  await mount(db)
  await expect.element(row('Tune 000')).toBeVisible()
  await expect.element(tunes()).toHaveAttribute('aria-rowcount', String(MANY))
  await expect.poll(() => tunes().getByRole('row').elements().length).toBeLessThan(60)
  expect(tunes().getByRole('row').elements().length).toBeGreaterThan(10)
  await expect.element(row(`Tune ${MANY - 1}`)).not.toBeInTheDocument()
  await expect.element(row('Tune 000')).toHaveAttribute('aria-rowindex', '1')
})

it('reaches rows past the window from the keyboard, scrolling the pane to them', async () => {
  const db = openTestDb()
  await seedMany(db, MANY)
  await mount(db)
  await expect.element(row('Tune 000')).toBeVisible()
  await settled()
  const mounted = tunes().getByRole('row').elements()
  const last = Number(mounted.at(-1)!.getAttribute('aria-rowindex')) - 1
  const next = `Tune ${String(last + 1).padStart(3, '0')}`
  await expect.element(row(next)).not.toBeInTheDocument()
  // The window stays where it is, so the next row is one the list has not mounted yet.
  mounted.at(-1)!.focus({ preventScroll: true })
  await userEvent.keyboard('{ArrowDown}')
  await expect.element(row(next)).toHaveFocus()
  await expect.element(row(next)).toBeInViewport()
  await userEvent.keyboard('{End}')
  await expect.element(row(`Tune ${MANY - 1}`)).toHaveFocus()
  await expect.element(row(`Tune ${MANY - 1}`)).toBeInViewport()
})

it('mounts the rows a scroll of the pane brings into view', async () => {
  const db = openTestDb()
  await seedMany(db, MANY)
  await mount(db)
  await expect.element(row('Tune 000')).toBeVisible()
  const rowPx = await settled()
  const pane = tunes().element().closest<HTMLElement>('[data-pane-scroller]')!
  pane.scrollTop = 100 * rowPx
  await expect.element(row('Tune 100')).toBeInTheDocument()
  await expect.element(row('Tune 000')).not.toBeInTheDocument()
})

it('comes back from a pushed tune to the same place in a long catalog', async () => {
  const db = openTestDb()
  await seedMany(db, MANY)
  const { router } = await mount(db)
  await expect.element(row('Tune 000')).toBeVisible()
  const rowPx = await settled()
  const pane = tunes().element().closest<HTMLElement>('[data-pane-scroller]')!
  pane.scrollTop = 100 * rowPx
  await expect.element(row('Tune 100')).toBeInTheDocument()
  await expect.element(row('Tune 000')).not.toBeInTheDocument()
  const opened = tunes()
    .getByRole('row')
    .elements()
    .find((element) => {
      const box = element.getBoundingClientRect()
      return box.top > 200 && box.bottom < 600
    })!
  const name = opened.querySelector('[data-row-title]')!.textContent!
  const top = opened.getBoundingClientRect().top
  await row(name).click()
  await expect.element(tunePage()).toBeVisible()
  await router.navigate(-1)
  await expect.element(row(name)).toBeVisible()
  await expect.poll(() => row(name).element().getBoundingClientRect().top).toBe(top)
})
