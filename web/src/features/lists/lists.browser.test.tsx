import { page, userEvent } from 'vitest/browser'
import { expect, it, onTestFinished, vi } from 'vitest'
import type { PullRow } from '../../api/types'
import type * as ListsModule from '../../commands/lists'
import { deleteList, moveItem, setTuneInList } from '../../commands/lists'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalList, LocalListItem } from '../../db/types'
import { SEARCH_TUNES, TUNE_LIST, SELECT_TUNES, addTypedTitleLabel } from '../catalog/catalogCopy'
import { EDITED_YESTERDAY, editedLabel } from './editedLabel'
import {
  ADD_LIST,
  ADD_TUNES,
  addTuneName,
  CREATE_LIST,
  DELETE_LIST,
  EMPTY_LIST_TITLE,
  LIST_GONE,
  LIST_NAME_LABEL,
  LIST_NOT_CHANGED,
  NEW_LIST_TITLE,
  NO_LISTS_TITLE,
  NOT_PLAYABLE,
  REMOVE,
  RENAME,
  removeTuneName,
  RENAME_LIST_TITLE,
  SAVE_LIST_NAME,
} from './listsCopy'
import { PLAY } from '../player/transportCopy'
import type { Player } from '../player/usePlayer'
import { openLinkName } from '../links/linkNames'
import { closeRecordingName, playName } from '../recordings/recordingNames'
import { countTunes } from '../../text/format'
import { removedFromListToast, selectedTitle } from '../selection/selectionCopy'
import { listTunePath } from '../../layout/tuneHome'
import { EDIT_TUNE } from '../tune/tuneScreenCopy'
import { applyPullPage } from '../../sync/apply'
import { openTestDb } from '../../test/db'
import { tap } from '../../test/gestures'
import { fakePlayer } from '../../test/providers'
import { linkRow, recordingFile, recordingRow, tuneRow, userTuneRow } from '../../test/rows'
import { CANCEL, DONE } from '../../ui/confirmCopy'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { MOVE_TO_TOP } from '../../ui/moveMenu'
import { movedAnnouncement } from '../../ui/reorderCopy'
import { destination } from '../../layout/destinations'

import { CHOOSE_OR_PRESS_N, NO_TUNE_SELECTED } from '../../layout/DetailEmpty'
import { NEW_LIST, SIDEBAR } from '../../app/Sidebar'

import { renderApp } from '../../test/renderApp'
import type { TuneFormLauncher } from '../tune/formLauncher'
import { TUNE } from '../tune/tunePageCopy'
import { DELETE } from '../../ui/Confirm'
import { moveRowLabel } from '../../ui/reorder'
import { UNDO } from '../../ui/Toast'
import { FixedNow } from '../../ui/useNow'
import { META_LIST_SHOW_ARCHIVED } from './useListShowArchived'
import { setMeta } from '../../db/meta'
import { setTextSize, TEXT_SIZE_KEY } from '../../theme/appearance'
import { ARCHIVED } from '../tune/archiveLabels'
import { CHOOSE_A_LIST, NO_LIST_SELECTED } from './ListsLayout'
import { TAB_BAR } from '../../layout/tabs'

vi.mock('../../commands/lists', { spy: true })

const { moveItem: realMoveItem } = await vi.importActual<typeof ListsModule>('../../commands/lists')

const PHONE = { width: 390, height: 844 }
const WIDE = { width: 1280, height: 800 }
const AT = '2025-03-04T12:00:00.000Z'

const LISTS = destination('lists')

const TUNES = ["Soldier's Joy", 'Cluck Old Hen', 'Forked Deer', 'Kesh Jig', 'Big Sciota']
const slug = (title: string) => title.toLowerCase().replace(/[^a-z]+/g, '-')

/** Two lists: Thursday jam holds three tunes in order, Session sets one. */
async function seed(db: CrosstuneDb) {
  await db.tunes.bulkPut(TUNES.map((title) => tuneRow(slug(title), title, { key: 'D' })))
  await db.user_tunes.bulkPut(TUNES.map((title) => userTuneRow(`u-${slug(title)}`, slug(title))))
  const list = (id: string, name: string, position: number): LocalList => ({
    id,
    created_at: AT,
    updated_at: AT,
    deleted_at: null,
    server_seq: 0,
    name,
    position,
  })
  await db.lists.bulkPut([list('l1', 'Thursday jam', 0), list('l2', 'Session sets', 1)])
  const item = (listId: string, title: string, position: number): LocalListItem => ({
    id: `${listId}-${slug(title)}`,
    created_at: AT,
    updated_at: AT,
    deleted_at: null,
    server_seq: 0,
    list_id: listId,
    user_tune_id: `u-${slug(title)}`,
    position,
  })
  await db.list_items.bulkPut([
    item('l1', "Soldier's Joy", 0),
    item('l1', 'Cluck Old Hen', 1),
    item('l1', 'Forked Deer', 2),
    item('l2', 'Kesh Jig', 0),
  ])
}

async function mount(
  path: string,
  frame = PHONE,
  {
    player,
    before,
    density,
  }: {
    player?: Player
    before?: (db: CrosstuneDb) => Promise<unknown>
    density?: 'pointer' | 'touch'
  } = {},
) {
  const db = openTestDb()
  await seed(db)
  await before?.(db)
  const launcher = { open: vi.fn<TuneFormLauncher['open']>() }
  const app = await renderApp({ path, db, frame, launcher, player, density })
  return { ...app, db, launcher }
}

/** A recording of Soldier's Joy this device holds, so its row plays it. */
const heldRecording = async (db: CrosstuneDb) => {
  await db.recordings.put(recordingRow('rec1', { tune_id: 'soldier-s-joy' }))
  await db.recording_files.put(
    recordingFile('rec1', { blob: new Blob(['x'], { type: 'audio/mp4' }) }),
  )
}

const at = (router: { state: { location: { pathname: string } } }) => () =>
  router.state.location.pathname
const sidebar = () => page.getByRole('navigation', { name: SIDEBAR })
const listRows = () => page.getByRole('grid', { name: LISTS.label })
const tuneRows = () => page.getByRole('grid', { name: TUNE_LIST })
const rowTitles = () =>
  tuneRows()
    .getByRole('row')
    .elements()
    .map((e) => e.querySelector('[data-row-title]')?.textContent)
const activeItems = async (db: CrosstuneDb, listId: string) =>
  (await db.list_items.where('list_id').equals(listId).toArray()).filter((i) => !i.deleted_at)
// A plain string with quotes in it does not survive the text locator's own quoting.
const literally = (text: string) => new RegExp(text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'))

it('lists every list with its count and edited date on the phone', async () => {
  await mount('/lists')
  await expect.element(page.getByRole('heading', { level: 1, name: LISTS.label })).toBeVisible()
  const jam = listRows().getByRole('row', { name: /Thursday jam/ })
  await expect.element(jam).toHaveTextContent(countTunes(3))
  await expect.element(jam).toHaveTextContent(editedLabel(AT))
  await expect
    .element(listRows().getByRole('row', { name: /Session sets/ }))
    .toHaveTextContent(countTunes(1))
  await expect.element(page.getByRole('button', { name: ADD_LIST })).toBeVisible()
})

it('dates each list by the fixed clock when one is set', async () => {
  const db = openTestDb()
  await seed(db)
  const nextDay = Date.parse(AT) + 86_400_000
  await renderApp({
    path: '/lists',
    db,
    wrap: (app) => <FixedNow value={nextDay}>{app}</FixedNow>,
  })
  await expect
    .element(listRows().getByRole('row', { name: /Thursday jam/ }))
    .toHaveTextContent(EDITED_YESTERDAY)
})

it('opens a list from its row, and renames one from the row actions', async () => {
  const { router, db } = await mount('/lists')
  await listRows()
    .getByRole('row', { name: /Session sets/ })
    .getByRole('button', { name: RENAME })
    .click()
  const dialog = page.getByRole('dialog', { name: RENAME_LIST_TITLE })
  const field = dialog.getByRole('textbox', { name: LIST_NAME_LABEL })
  await expect.element(field).toHaveValue('Session sets')
  await field.fill('Irish sets')
  await dialog.getByRole('button', { name: SAVE_LIST_NAME }).click()
  await expect.poll(async () => (await db.lists.get('l2'))?.name).toBe('Irish sets')
  await expect.element(dialog).not.toBeInTheDocument()
  await listRows()
    .getByRole('row', { name: /Irish sets/ })
    .click()
  await expect.poll(at(router)).toBe('/lists/l2')
  await expect.element(page.getByRole('heading', { level: 1, name: 'Irish sets' })).toBeVisible()
})

it('creates a list from the sidebar and shows it there', async () => {
  const { db } = await mount('/catalog', WIDE)
  await sidebar().getByRole('button', { name: NEW_LIST }).click()
  const dialog = page.getByRole('dialog', { name: NEW_LIST_TITLE })
  await dialog.getByRole('textbox', { name: LIST_NAME_LABEL }).fill('Square dance')
  await dialog.getByRole('button', { name: CREATE_LIST }).click()
  await expect.element(sidebar().getByRole('link', { name: 'Square dance' })).toBeVisible()
  await expect.element(dialog).not.toBeInTheDocument()
  expect((await db.lists.toArray()).map((list) => list.name)).toContain('Square dance')
})

it('says what the detail column waits for at the lists root and in a list on wide', async () => {
  await mount('/lists', WIDE)
  const detail = () => page.getByRole('main', { name: TUNE })
  await expect.element(detail().getByRole('heading', { name: NO_LIST_SELECTED })).toBeVisible()
  await expect.element(detail().getByText(CHOOSE_A_LIST)).toBeVisible()
  await listRows()
    .getByRole('row', { name: /Thursday jam/ })
    .click()
  await expect.element(detail().getByRole('heading', { name: NO_TUNE_SELECTED })).toBeVisible()
  await expect.element(detail().getByText(CHOOSE_OR_PRESS_N)).toBeVisible()
  await expect.element(page.getByText(NO_LIST_SELECTED)).not.toBeInTheDocument()
})

it('shows a list in the content column on wide and its tune in the detail beside it', async () => {
  const { router } = await mount('/lists/l1', WIDE)
  await expect.element(page.getByRole('heading', { level: 1, name: 'Thursday jam' })).toBeVisible()
  await expect.poll(rowTitles).toEqual(["Soldier's Joy", 'Cluck Old Hen', 'Forked Deer'])
  await tuneRows()
    .getByRole('row', { name: /Cluck Old Hen/ })
    .click()
  await expect.poll(at(router)).toBe('/lists/l1/tunes/cluck-old-hen')
  await expect
    .element(page.getByRole('main', { name: TUNE }).getByRole('heading', { level: 1 }))
    .toHaveTextContent('Cluck Old Hen')
  await expect.element(tuneRows()).toBeVisible()
  await expect.element(page.getByRole('heading', { level: 1, name: 'Thursday jam' })).toBeVisible()
})

it('replaces the open tune in the detail as ArrowDown walks the rows on wide', async () => {
  const { router } = await mount('/lists/l1/tunes/soldier-s-joy', WIDE)
  const joy = tuneRows().getByRole('row', { name: /Soldier's Joy/ })
  await expect.element(joy).toHaveAttribute('aria-selected', 'true')
  ;(joy.element() as HTMLElement).focus()
  await userEvent.keyboard('{ArrowDown}')
  await expect.poll(at(router)).toBe('/lists/l1/tunes/cluck-old-hen')
  expect(router.state.historyAction).toBe('REPLACE')
  await expect
    .element(page.getByRole('main', { name: TUNE }).getByRole('heading', { level: 1 }))
    .toHaveTextContent('Cluck Old Hen')
  await expect
    .element(tuneRows().getByRole('row', { name: /Cluck Old Hen/ }))
    .toHaveAttribute('aria-selected', 'true')
})

it('pushes a tune over the list on the phone, and Back returns to the list', async () => {
  const { router } = await mount('/lists/l1')
  await tuneRows()
    .getByRole('row', { name: /Forked Deer/ })
    .click()
  await expect.poll(at(router)).toBe('/lists/l1/tunes/forked-deer')
  // The hidden list leaves the accessibility tree.
  await expect.element(tuneRows()).not.toBeInTheDocument()
  // The pane bar's Back comes before the page's own link to the list.
  await page
    .getByRole('main', { name: TUNE })
    .getByRole('link', { name: 'Thursday jam' })
    .first()
    .click()
  await expect.poll(at(router)).toBe('/lists/l1')
  await expect.element(tuneRows()).toBeVisible()
})

/** Moves the row titled `title` to the top with its keyboard drag, a key at a time. */
async function moveToTopByKeyboard(title: string) {
  const move = page.getByRole('button', { name: moveRowLabel(title) })
  await expect.element(move).toBeEnabled()
  ;(
    tuneRows()
      .getByRole('row', { name: new RegExp(title) })
      .element() as HTMLElement
  ).focus()
  // The arrows walk the row's controls in order, the status glyph's tip first.
  for (let step = 0; step < 4 && document.activeElement !== move.element(); step++) {
    const before = document.activeElement
    await userEvent.keyboard('{ArrowRight}')
    await expect.poll(() => document.activeElement).not.toBe(before)
  }
  await expect.element(move).toHaveFocus()
  const dropTarget = () => document.activeElement?.getAttribute('aria-label')
  await userEvent.keyboard('{Enter}')
  await expect.poll(dropTarget).toMatch(/^Insert /)
  // Each key waits for the drag to take the one before it, as a person's keys would.
  for (let step = 0; step < 4 && !dropTarget()?.startsWith('Insert before'); step++) {
    const before = dropTarget()
    await userEvent.keyboard('{ArrowUp}')
    await expect.poll(dropTarget).not.toBe(before)
  }
  expect(dropTarget()).toMatch(/^Insert before Soldier's Joy/)
  await userEvent.keyboard('{Enter}')
}

it('reorders from the keyboard and announces where the tune landed', async () => {
  const { db } = await mount('/lists/l1', WIDE)
  await moveToTopByKeyboard('Forked Deer')
  await expect.poll(rowTitles).toEqual(['Forked Deer', "Soldier's Joy", 'Cluck Old Hen'])
  await expect
    .element(page.getByRole('status').filter({ hasText: movedAnnouncement('Forked Deer', 1, 3) }))
    .toBeInTheDocument()
  await expect
    .poll(async () =>
      (await activeItems(db, 'l1')).sort((a, b) => a.position - b.position).map((i) => i.id),
    )
    .toEqual(['l1-forked-deer', 'l1-soldier-s-joy', 'l1-cluck-old-hen'])
})

it('settles a move a sync lands under in the stored order, announcing the drop', async () => {
  let release!: () => void
  const held = new Promise<void>((resolve) => (release = resolve))
  vi.mocked(moveItem).mockImplementationOnce(async (...args) => {
    await held
    await realMoveItem(...args)
  })
  const { db } = await mount('/lists/l1', WIDE)
  await moveToTopByKeyboard('Forked Deer')
  await expect.poll(rowTitles).toEqual(['Forked Deer', "Soldier's Joy", 'Cluck Old Hen'])
  const said = movedAnnouncement('Forked Deer', 1, 3)
  const status = page.getByRole('status').filter({ hasText: said })
  await expect.element(status).toBeInTheDocument()

  // Another device moved Cluck Old Hen to the top, and the sync lands before the write.
  const later = new Date(Date.now() + 60_000).toISOString()
  const synced = ['l1-cluck-old-hen', 'l1-soldier-s-joy', 'l1-forked-deer']
  const rows = await Promise.all(
    synced.map(async (id, position) => ({
      table: 'list_items',
      row: { ...(await db.list_items.get(id))!, position, updated_at: later, server_seq: 9 },
    })),
  )
  await applyPullPage(db, rows as unknown as PullRow[], 9)
  // The local move replays onto the synced order: still before Soldier's Joy.
  await expect.poll(rowTitles).toEqual(['Cluck Old Hen', 'Forked Deer', "Soldier's Joy"])

  const stored = async () =>
    (await activeItems(db, 'l1')).sort((a, b) => a.position - b.position).map((i) => i.id)
  expect(await stored()).toEqual(synced)

  release()
  await expect.poll(stored).toEqual(['l1-cluck-old-hen', 'l1-forked-deer', 'l1-soldier-s-joy'])
  await expect.poll(rowTitles).toEqual(['Cluck Old Hen', 'Forked Deer', "Soldier's Joy"])
  // The live region spoke once, for the musician's drop; the sync is not their move.
  await expect.element(status).toBeInTheDocument()
})

it('reorders while a tune is open beside the list, leaving the tune open', async () => {
  const { router } = await mount('/lists/l1/tunes/soldier-s-joy', WIDE)
  await expect
    .element(page.getByRole('main', { name: TUNE }).getByRole('heading', { level: 1 }))
    .toHaveTextContent("Soldier's Joy")
  await moveToTopByKeyboard('Forked Deer')
  await expect.poll(rowTitles).toEqual(['Forked Deer', "Soldier's Joy", 'Cluck Old Hen'])
  await expect.poll(at(router)).toBe('/lists/l1/tunes/soldier-s-joy')
})

it('offers the move items in the row menu', async () => {
  await mount('/lists/l1', WIDE)
  const row = tuneRows().getByRole('row', { name: /Cluck Old Hen/ })
  await row.click({ button: 'right' })
  await page.getByRole('menuitem', { name: MOVE_TO_TOP }).click()
  await expect.poll(rowTitles).toEqual(['Cluck Old Hen', "Soldier's Joy", 'Forked Deer'])
})

it('deletes the list after asking and leaves it with no entry to return to', async () => {
  const { router, db } = await mount('/catalog')
  await page
    .getByRole('navigation', { name: TAB_BAR })
    .getByRole('link', { name: LISTS.label })
    .click()
  await expect.poll(at(router)).toBe('/lists')
  await listRows()
    .getByRole('row', { name: /Thursday jam/ })
    .click()
  await expect.poll(at(router)).toBe('/lists/l1')
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: DELETE_LIST }).click()
  await page.getByRole('alertdialog').getByRole('button', { name: DELETE }).click()
  await expect.poll(at(router)).toBe('/lists')
  await expect.poll(async () => (await db.lists.get('l1'))?.deleted_at).toBeTruthy()
  await expect
    .element(listRows().getByRole('row', { name: /Thursday jam/ }))
    .not.toBeInTheDocument()
  await router.navigate(-1)
  await expect.poll(at(router)).toBe('/catalog')
})

it('removes a tune from its row with an Undo toast', async () => {
  const { db } = await mount('/lists/l1', WIDE)
  const row = tuneRows().getByRole('row', { name: /Cluck Old Hen/ })
  await row.hover()
  await row.getByRole('button', { name: REMOVE }).click()
  await expect.poll(rowTitles).toEqual(["Soldier's Joy", 'Forked Deer'])
  await expect
    .element(page.getByText(literally(removedFromListToast(1, 'Thursday jam'))))
    .toBeVisible()
  await page.getByRole('button', { name: UNDO }).click()
  await expect.poll(rowTitles).toEqual(["Soldier's Joy", 'Cluck Old Hen', 'Forked Deer'])
  await expect.poll(async () => (await activeItems(db, 'l1')).length).toBe(3)
})

it("a list row's Edit opens the tune in the list", async () => {
  const { launcher, router } = await mount('/lists/l1', WIDE)
  const row = tuneRows().getByRole('row', { name: /Forked Deer/ })
  await row.hover()
  await row.getByRole('button', { name: EDIT_TUNE }).click()
  await expect.poll(at(router)).toBe(listTunePath('l1', 'forked-deer'))
  expect(launcher.open).not.toHaveBeenCalled()
})

it('offers Select tunes in More, which starts selecting', async () => {
  await mount('/lists/l1', WIDE)
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: SELECT_TUNES }).click()
  await expect.element(page.getByText(selectedTitle(0), { exact: true })).toBeVisible()
})

it('adds tunes from the picker, and takes one in the list back out', async () => {
  const { db } = await mount('/lists/l1', WIDE)
  await page.getByRole('button', { name: ADD_TUNES }).click()
  const dialog = page.getByRole('dialog', { name: ADD_TUNES })
  const search = dialog.getByRole('searchbox', { name: SEARCH_TUNES })
  await search.fill('o')
  expect(dialog.getByRole('button', { name: CANCEL }).elements()).toHaveLength(0)
  await dialog.getByRole('row', { name: removeTuneName('Cluck Old Hen'), exact: true }).click()
  await expect.poll(async () => (await activeItems(db, 'l1')).length).toBe(2)
  await search.fill('Big')
  await dialog.getByRole('row', { name: addTuneName('Big Sciota'), exact: true }).click()
  await expect.poll(async () => (await activeItems(db, 'l1')).length).toBe(3)
  await dialog.getByRole('button', { name: DONE }).click()
  await expect.element(dialog).not.toBeInTheDocument()
  await expect.poll(rowTitles).toContain('Big Sciota')
  await expect.poll(rowTitles).not.toContain('Cluck Old Hen')
})

it('says on the list when a tune picked before Done could not be added', async () => {
  await mount('/lists/l1', WIDE)
  let refuse = () => {}
  vi.mocked(setTuneInList).mockImplementationOnce(
    () =>
      new Promise((_, reject) => {
        refuse = () => reject(new Error('Disk full'))
      }),
  )
  await page.getByRole('button', { name: ADD_TUNES }).click()
  const dialog = page.getByRole('dialog', { name: ADD_TUNES })
  await dialog.getByRole('row', { name: addTuneName('Big Sciota'), exact: true }).click()
  await dialog.getByRole('button', { name: DONE }).click()
  await expect.element(dialog).not.toBeInTheDocument()
  refuse()
  await expect.element(page.getByRole('alert')).toHaveTextContent(LIST_NOT_CHANGED)
})

it('the list picker adds a new tune and stays open', async () => {
  const { db } = await mount('/lists/l1', WIDE)
  await page.getByRole('button', { name: ADD_TUNES }).click()
  const dialog = page.getByRole('dialog', { name: ADD_TUNES })
  await dialog.getByRole('searchbox', { name: SEARCH_TUNES }).fill('Sally Goodin')
  await dialog
    .getByRole('button', {
      name: addTypedTitleLabel({ kind: 'create', title: 'Sally Goodin', another: false }),
    })
    .click()
  await expect
    .element(dialog.getByRole('row', { name: removeTuneName('Sally Goodin'), exact: true }))
    .toBeVisible()
  await expect.element(dialog).toBeVisible()
  await expect
    .element(dialog.getByRole('searchbox', { name: SEARCH_TUNES }))
    .toHaveValue('Sally Goodin')
  await expect.poll(() => db.tunes.where('title').equals('Sally Goodin').count()).toBe(1)
})

it('draws list placeholder rows while there are no lists', async () => {
  await renderApp({ path: LISTS.root, db: openTestDb(), frame: WIDE })
  await expect.element(page.getByRole('heading', { name: NO_LISTS_TITLE })).toBeVisible()
  await expect
    .poll(() => document.querySelectorAll('[data-placeholder-row]').length)
    .toBeGreaterThan(0)
})

it('shows an empty list with a way to add tunes', async () => {
  const { db } = await mount('/lists/l2', WIDE)
  await expect.poll(rowTitles).toEqual(['Kesh Jig'])
  await db.list_items.update('l2-kesh-jig', { deleted_at: AT })
  await expect.element(page.getByRole('heading', { name: EMPTY_LIST_TITLE })).toBeVisible()
})

it('leaves a list deleted elsewhere, saying it is gone', async () => {
  const { router, db } = await mount('/lists/l2', WIDE)
  await expect.element(page.getByRole('heading', { level: 1, name: 'Session sets' })).toBeVisible()
  await deleteList(db, 'l2')
  await expect.poll(at(router)).toBe('/lists')
  await expect.element(page.getByText(LIST_GONE)).toBeVisible()
})

it("plays a row's recording in the list's context", async () => {
  const player = fakePlayer()
  const { router } = await mount('/lists/l1', WIDE, { player, before: heldRecording })
  await tuneRows()
    .getByRole('button', { name: playName("Soldier's Joy") })
    .click()
  await expect
    .poll(() => player.play)
    .toHaveBeenCalledWith(
      { kind: 'recording', id: 'rec1' },
      {
        origin: {
          context: 'list',
          listId: 'l1',
          report: { source: 'list', queue: 'single', trigger: 'chosen' },
        },
      },
    )
  // The control answers alone; the row's own press would open the tune.
  await expect.poll(at(router)).toBe('/lists/l1')
})

it('draws no visible position, and holds it in the row text content', async () => {
  await mount('/lists/l1', WIDE, { player: fakePlayer(), before: heldRecording })
  const row = tuneRows().getByRole('row', { name: /^Soldier's Joy, Key D/ })
  await expect.element(row).toBeVisible()
  expect(tuneRows().element().querySelector('[data-position]')).toBeNull()
  // The position leads the row's content, not its accessible name.
  await expect.element(row.getByText('1,', { exact: true })).toBeInTheDocument()
  await expect.poll(() => row.element().textContent).toMatch(/^1, .*Soldier's Joy/)
})

it('says when a tune in the list has nothing to play, and leaves its slot empty', async () => {
  await mount('/lists/l1', WIDE, { player: fakePlayer(), before: heldRecording })
  const row = tuneRows().getByRole('row', { name: /Cluck Old Hen/ })
  await expect.element(row).toHaveAccessibleName(new RegExp(NOT_PLAYABLE))
  await expect.element(row.getByText(NOT_PLAYABLE)).toBeVisible()
  expect(row.getByRole('button', { name: playName('Cluck Old Hen') }).elements()).toHaveLength(0)
  await expect.poll(() => slotAfterKey(row.element())?.childElementCount).toBe(0)
  expect(slotAfterKey(row.element())?.textContent).toBe('')
})

it('says Archived before the reason an archived tune cannot play', async () => {
  await mount('/lists/l1', WIDE, {
    before: async (db) => {
      await setMeta(db, META_LIST_SHOW_ARCHIVED, true)
      await db.user_tunes.update('u-cluck-old-hen', { archived_at: AT })
    },
  })
  const row = tuneRows().getByRole('row', { name: /Cluck Old Hen/ })
  await expect.element(row).toBeVisible()
  await expect.element(row).toHaveAccessibleName(new RegExp(NOT_PLAYABLE))
  const name = row.element().getAttribute('aria-label')
  expect(name!.indexOf(ARCHIVED)).toBeGreaterThan(-1)
  expect(name!.indexOf(ARCHIVED)).toBeLessThan(name!.indexOf(NOT_PLAYABLE))
})

// A word as long as Independence has no room beside the chip, key, and control at Large, or at
// any size on the smallest phones.
it.each([
  ['regular', 375, "The Lady's Walpole Reel and the Boston Fancy", 'beside'],
  ['large', 320, 'Independence and the Breckenridge Reel', 'under'],
  ['regular', 320, 'Independence', 'under'],
] as const)(
  'keeps a long archived title, chip, long key, and play control whole in a narrow list at the %s text size, %ipx wide',
  async (textSize, width, title, chipPlace) => {
    onTestFinished(() => {
      setTextSize('regular')
      localStorage.removeItem(TEXT_SIZE_KEY)
    })
    setTextSize(textSize)
    await mount(
      '/lists/l1',
      { width, height: 800 },
      {
        player: fakePlayer(),
        before: async (db) => {
          await setMeta(db, META_LIST_SHOW_ARCHIVED, true)
          await heldRecording(db)
          await db.tunes.update('soldier-s-joy', { title, key: 'A', modes: ['mixolydian'] })
          await db.user_tunes.update('u-soldier-s-joy', { archived_at: AT })
        },
      },
    )
    const row = tuneRows().getByRole('row', { name: literally(title) })
    await expect.element(row).toBeVisible()
    await expect.element(row.getByRole('button', { name: playName(title) })).toBeVisible()
    const rowBox = row.element().getBoundingClientRect()
    const titleElement = row.element().querySelector('[data-row-title]')!
    const [titleBox, chip, key, play] = [
      titleElement,
      row.getByText(ARCHIVED, { exact: true }).element(),
      row.element().querySelector('[data-pitch]')!,
      row.getByRole('button', { name: playName(title) }).element(),
    ].map((element) => element.getBoundingClientRect()) as [DOMRect, DOMRect, DOMRect, DOMRect]
    const parts = [titleBox, chip, key, play]
    for (const box of parts) {
      expect(box.left).toBeGreaterThanOrEqual(rowBox.left)
      expect(box.right).toBeLessThanOrEqual(rowBox.right)
      expect(box.top).toBeGreaterThanOrEqual(rowBox.top)
      expect(box.bottom).toBeLessThanOrEqual(rowBox.bottom)
    }
    parts.forEach((first, at) =>
      parts.slice(at + 1).forEach((second) => {
        const overlaps =
          first.left < second.right &&
          second.left < first.right &&
          first.top < second.bottom &&
          second.top < first.bottom
        expect(overlaps).toBe(false)
      }),
    )
    expect(titleElement.scrollWidth).toBeLessThanOrEqual(titleElement.clientWidth)
    for (const word of title.split(' ')) expect(linesOf(titleElement, word)).toBe(1)
    if (chipPlace === 'under') {
      // Under the title from its start edge, with Play still at the row's end.
      expect(chip.top).toBeGreaterThanOrEqual(titleBox.bottom)
      expect(chip.left).toBeCloseTo(titleBox.left, 0)
      expect(key.top).toBeGreaterThanOrEqual(titleBox.bottom)
    } else {
      expect(chip.left).toBeGreaterThanOrEqual(titleBox.right)
    }
    expect(play.left).toBeGreaterThanOrEqual(key.right)
  },
)

/** How many lines a word of an element's text is drawn on. */
function linesOf(element: Element, word: string): number {
  const text = element.firstChild!
  const start = text.textContent!.indexOf(word)
  const range = document.createRange()
  range.setStart(text, start)
  range.setEnd(text, start + word.length)
  const tops = [...range.getClientRects()]
    .filter((rect) => rect.width > 0)
    .map((rect) => Math.round(rect.top))
  return new Set(tops).size
}

/** A row's play slot, which comes after the box that holds its key pill. */
function slotAfterKey(row: Element): Element | null | undefined {
  let part = row.querySelector('[data-pitch]')?.parentElement?.parentElement
  while (part && !part.nextElementSibling) part = part.parentElement
  return part?.nextElementSibling?.firstElementChild
}

it.each(['pointer', 'touch'] as const)(
  'marks the row whose recording the player holds on %s',
  async (density) => {
    const player = fakePlayer({ item: { kind: 'recording', id: 'rec1' } })
    await mount('/lists/l1', WIDE, { player, before: heldRecording, density })
    const row = tuneRows().getByRole('row', { name: /Soldier's Joy/ })
    const other = tuneRows().getByRole('row', { name: /Forked Deer/ })
    await expect.element(row).toHaveAttribute('data-playing')
    await expect.element(other).not.toHaveAttribute('data-playing')
    await row.getByRole('button', { name: closeRecordingName("Soldier's Joy") }).click()
    await expect.poll(() => player.close).toHaveBeenCalled()
  },
)

it.each([
  ['phone', 'touch', PHONE],
  ['wide', 'pointer', WIDE],
] as const)(
  'holds the rows still as selecting starts and ends on %s, with Play out of reach',
  async (_, density, frame) => {
    await mount('/lists/l1', frame, { player: fakePlayer(), before: heldRecording, density })
    const play = page.getByRole('button', { name: PLAY, exact: true })
    await expect.element(play).toBeVisible()
    // The line wraps a row on a phone, and loads apart from Play.
    await expect.poll(() => tuneRows().getByText(NOT_PLAYABLE).elements().length).toBe(2)
    const tops = () =>
      tuneRows()
        .getByRole('row')
        .elements()
        .map((row) => row.getBoundingClientRect().top)
    const resting = tops()
    await page.getByRole('button', { name: MORE_ACTIONS }).click()
    await page.getByRole('menuitem', { name: SELECT_TUNES }).click()
    await expect.element(page.getByText(selectedTitle(0), { exact: true })).toBeVisible()
    expect(tops()).toEqual(resting)
    expect(play.query()).toBeNull()
    await page.getByRole('button', { name: DONE, exact: true }).click()
    await expect.element(play).toBeVisible()
    expect(tops()).toEqual(resting)
  },
)

it('selects the rows between on a Shift-click, beginning at the open tune', async () => {
  const addTwo = (db: CrosstuneDb) =>
    db.list_items.bulkPut(
      ['Kesh Jig', 'Big Sciota'].map((title, at) => ({
        id: `l1-${slug(title)}`,
        created_at: AT,
        updated_at: AT,
        deleted_at: null,
        server_seq: 0,
        list_id: 'l1',
        user_tune_id: `u-${slug(title)}`,
        position: 3 + at,
      })),
    )
  const path = listTunePath('l1', 'forked-deer')
  const { router } = await mount(path, WIDE, { before: addTwo })
  const row = (title: string) => tuneRows().getByRole('row', { name: literally(title) })
  const selected = () =>
    tuneRows()
      .getByRole('row', { selected: true })
      .elements()
      .map((element) => element.querySelector('[data-row-title]')?.textContent)
  await expect.poll(selected).toEqual(['Forked Deer'])

  await row('Big Sciota').click({ modifiers: ['Shift'] })
  await expect.poll(selected).toEqual(['Forked Deer', 'Kesh Jig', 'Big Sciota'])
  await expect.element(page.getByText(selectedTitle(3), { exact: true })).toBeVisible()
  await userEvent.keyboard('{Shift>}{ArrowUp}{/Shift}')
  await expect.poll(selected).toEqual(['Forked Deer', 'Kesh Jig'])
  expect(at(router)()).toBe(path)
})

it.each([
  ['recording', 'pointer', playName("Soldier's Joy"), heldRecording],
  ['recording', 'touch', playName("Soldier's Joy"), heldRecording],
  [
    'link',
    'pointer',
    openLinkName('example.com'),
    // An address with no player, so its control opens the site.
    (db: CrosstuneDb) => db.recording_links.put(linkRow('k1', 'soldier-s-joy')),
  ],
] as const)(
  "selects a row by its key, with its %s's play control out of reach, on %s",
  async (_, density, controlName, before) => {
    const player = fakePlayer()
    const openWindow = vi.spyOn(window, 'open').mockReturnValue(null)
    const { router } = await mount('/lists/l1', WIDE, { player, before, density })
    const row = tuneRows().getByRole('row', { name: /^Soldier's Joy/ })
    const control = row.getByRole('button', { name: controlName })
    await expect.element(control).toBeVisible()
    await page.getByRole('button', { name: MORE_ACTIONS }).click()
    await page.getByRole('menuitem', { name: SELECT_TUNES }).click()
    await expect.element(row).toHaveAttribute('aria-selected', 'false')
    await expect.element(control).not.toBeInTheDocument()

    const press = () => {
      const target = page.elementLocator(row.element().querySelector('[data-pitch]')!)
      return density === 'touch' ? tap(target) : target.click()
    }
    await press()
    await expect.element(row).toHaveAttribute('aria-selected', 'true')
    await press()
    await expect.element(row).toHaveAttribute('aria-selected', 'false')
    expect(player.play).not.toHaveBeenCalled()
    expect(openWindow).not.toHaveBeenCalled()
    expect(at(router)()).toBe('/lists/l1')

    await page.getByRole('button', { name: DONE, exact: true }).click()
    await expect.element(control).toBeVisible()
  },
)
