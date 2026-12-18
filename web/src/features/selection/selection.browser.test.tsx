import { page, userEvent, type Locator } from 'vitest/browser'
import { expect, it } from 'vitest'
import type { PullRow } from '../../api/types'
import { RECORD_LABEL, TAB_BAR } from '../../layout/tabs'
import { createList } from '../../commands/lists'
import { setInstruments } from '../../commands/settings'
import { createTune } from '../../commands/tunes'
import { STATUS_LABELS } from '../../constants'
import type { CrosstuneDb } from '../../db/schema'
import { ADD_TO_LIST } from '../lists/listPickerCopy'
import { EMPTY_LIST_TITLE } from '../lists/listsCopy'
import {
  archiveLabel,
  EDIT_SELECTED,
  editedToast,
  editTunesTitle,
  MIXED,
  removedFromListToast,
  removeFromListLabel,
  SAVE_EDIT,
  SELECT,
  SELECT_ALL,
  selectedTitle,
  SET_STATUS,
  setStatusLabel,
  SELECTION_ACTIONS,
  MORE_CAPTION,
} from './selectionCopy'
import { DETAIL_LABELS } from '../tune/detailFields'
import { ADD_TO_LIST_TITLE } from '../tune/tuneScreenCopy'
import { LISTS_GROUP } from '../tune/attributeCopy'
import { applyPullPage } from '../../sync/apply'
import { openTestDb } from '../../test/db'
import { tuneRow, userTuneRow } from '../../test/rows'
import { DONE } from '../../ui/confirmCopy'
import { NOT_SET } from '../../ui/fieldCopy'
import { pressPage } from '../../test/pressPage'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { NAME_LABEL, removeName } from '../names/namesCopy'

import { COLUMN_DEFAULT, COLUMN_MIN } from '../../layout/listColumnWidth'

import { longPress, tap } from '../../test/gestures'
import { typeDate } from '../../test/dateField'
import { CLEAR_DATE } from '../../ui/partialDate'
import { renderApp } from '../../test/renderApp'
import { TUNE } from '../tune/tunePageCopy'
import { UNDO } from '../../ui/Toast'
import { TUNE_LIST, SELECT_TUNES } from '../catalog/catalogCopy'

const PHONE = { width: 390, height: 844 }
const WIDE = { width: 1280, height: 800 }
const AT = '2025-03-04T12:00:00.000Z'

/** Four tunes, in title order Angeline, Cluck, Forked, Soldier's, each with its own status. */
async function seedCatalog(db: CrosstuneDb): Promise<Record<string, string>> {
  const ids: Record<string, string> = {}
  const add = async (
    title: string,
    status: 'known' | 'learning' | 'want_to_learn',
    tune: Partial<Parameters<typeof createTune>[1]> = {},
  ) => {
    ids[title] = (
      await createTune(
        db,
        { composer_names: [], title, ...tune },
        { learned_from_names: [], status },
      )
    ).tuneId
  }
  await add('Angeline the Baker', 'want_to_learn', { modes: ['major'] })
  await add('Cluck Old Hen', 'learning', { modes: ['dorian'] })
  await add('Forked Deer', 'known')
  await add("Soldier's Joy", 'learning')
  return ids
}

/** A tune and its user tune deleted on another device, as the sync applier stores them. */
async function pullDeletion(db: CrosstuneDb, tuneId: string) {
  // Later than the local writes still in the outbox, so the pull is not skipped as older.
  const at = new Date(Date.now() + 60_000).toISOString()
  const tune = (await db.tunes.get(tuneId))!
  const userTune = (await db.user_tunes.where('tune_id').equals(tuneId).first())!
  const rows = [
    { table: 'tunes', row: { ...tune, deleted_at: at, updated_at: at, server_seq: 7 } },
    { table: 'user_tunes', row: { ...userTune, deleted_at: at, updated_at: at, server_seq: 8 } },
  ] as unknown as PullRow[]
  await applyPullPage(db, rows, 8)
}

const archivedAt = async (db: CrosstuneDb, tuneId: string) =>
  (await db.user_tunes.where('tune_id').equals(tuneId).first())?.archived_at ?? null

const tunes = () => page.getByRole('grid', { name: TUNE_LIST })
const row = (title: string) => tunes().getByRole('row', { name: new RegExp(title) })
const tabs = () => page.getByRole('navigation', { name: TAB_BAR })
const statusOf = async (db: CrosstuneDb, tuneId: string) =>
  (await db.user_tunes.where('tune_id').equals(tuneId).first())?.status

async function startSelecting() {
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: SELECT_TUNES }).click()
}

it('selects with clicks and a shift-click, then sets status with Undo', async () => {
  const db = openTestDb()
  const ids = await seedCatalog(db)
  await renderApp({ path: '/catalog', db, frame: WIDE })
  await expect.element(row('Forked Deer')).toBeVisible()
  await startSelecting()
  await expect.element(page.getByRole('button', { name: SELECT_ALL })).toHaveFocus()

  await row('Angeline').click()
  await row('Cluck').click()
  await row('Forked').click({ modifiers: ['Shift'] })
  await expect.element(page.getByText(selectedTitle(3), { exact: true })).toBeVisible()
  await expect.element(row('Forked')).toHaveAttribute('aria-selected', 'true')
  await expect.element(row('Soldier')).toHaveAttribute('aria-selected', 'false')
  for (const name of [SET_STATUS, EDIT_SELECTED, ADD_TO_LIST, MORE_ACTIONS, DONE]) {
    await expect.element(page.getByRole('button', { name, exact: true })).toBeVisible()
  }

  await page.getByRole('button', { name: SET_STATUS }).click()
  await page.getByRole('menuitem', { name: STATUS_LABELS.known }).click()
  await expect.element(page.getByText(setStatusLabel(3, 'known'))).toBeVisible()
  await expect.poll(() => statusOf(db, ids['Cluck Old Hen']!)).toBe('known')
  await expect.poll(() => statusOf(db, ids['Angeline the Baker']!)).toBe('known')
  // The action ends the mode.
  await expect.element(page.getByText(selectedTitle(3), { exact: true })).not.toBeInTheDocument()

  await page.getByRole('button', { name: UNDO }).click()
  await expect.poll(() => statusOf(db, ids['Cluck Old Hen']!)).toBe('learning')
  await expect.poll(() => statusOf(db, ids['Angeline the Baker']!)).toBe('want_to_learn')
  await expect.poll(() => statusOf(db, ids['Forked Deer']!)).toBe('known')
})

it.each([
  [COLUMN_DEFAULT, selectedTitle(3)],
  [COLUMN_MIN, '3'],
])('fits the count in a %ipx content column on pointer as "%s"', async (width, shown) => {
  localStorage.setItem('crosstune.columnWidth', String(width))
  const db = openTestDb()
  await seedCatalog(db)
  await renderApp({ path: '/catalog', db, frame: WIDE })
  await expect.element(row('Forked Deer')).toBeVisible()
  await startSelecting()
  await row('Angeline').click()
  await row('Cluck').click()
  await row('Forked').click()
  const title = page.getByText(shown, { exact: true })
  await expect.element(title).toBeVisible()
  const element = title.element().closest<HTMLElement>('[data-pane-title]')!
  await expect.poll(() => element.clientWidth).toBeGreaterThan(0)
  await expect.poll(() => element.scrollWidth - element.clientWidth).toBeLessThanOrEqual(0)
  // A short title is for the eye only; the full one stays in the accessibility tree.
  const full = page.getByText(selectedTitle(3), { exact: true })
  await expect.element(full).toBeInTheDocument()
  expect(full.element().closest('[aria-hidden="true"]')).toBeNull()
})

it("opens selection from a row's menu with that row selected", async () => {
  const db = openTestDb()
  await seedCatalog(db)
  await renderApp({ path: '/catalog', db, frame: WIDE })
  await row('Forked Deer').click({ button: 'right' })
  await page.getByRole('menuitem', { name: SELECT, exact: true }).click()
  await expect.element(page.getByText(selectedTitle(1), { exact: true })).toBeVisible()
  await expect.element(row('Forked Deer')).toHaveAttribute('aria-selected', 'true')
  await row('Cluck').click()
  await expect.element(page.getByText(selectedTitle(2), { exact: true })).toBeVisible()
  await page.getByRole('button', { name: DONE }).click()
  await expect.element(page.getByText(selectedTitle(2), { exact: true })).not.toBeInTheDocument()
  // Back to the rows it was opened from, on the row last pressed.
  await expect.element(row('Cluck')).toHaveFocus()
})

it('leaves the sidebar Record capsule available while selecting, and returns focus to More', async () => {
  const db = openTestDb()
  await seedCatalog(db)
  await renderApp({ path: '/catalog', db, frame: WIDE })
  await expect.element(row('Forked Deer')).toBeVisible()
  await startSelecting()
  await row('Forked').click()
  await expect.element(page.getByText(selectedTitle(1), { exact: true })).toBeVisible()
  // Not hidden: the capsule keeps its place in the accessibility tree and its focus.
  const record = page.getByTestId('record-control')
  await expect.element(record).not.toHaveAttribute('aria-hidden')
  await expect.element(record).not.toHaveAttribute('inert')
  await expect.element(page.getByRole('button', { name: RECORD_LABEL })).toBeVisible()
  await page.getByRole('button', { name: DONE }).click()
  await expect.element(page.getByRole('button', { name: MORE_ACTIONS })).toHaveFocus()
})

it('selects on touch from the menu a long press opens, then by taps', async () => {
  const db = openTestDb()
  await seedCatalog(db)
  await renderApp({ path: '/catalog', db, frame: PHONE, density: 'touch' })
  await expect.element(row('Forked Deer')).toBeVisible()
  await longPress(row('Forked Deer'))
  await page.getByRole('menuitem', { name: SELECT, exact: true }).click()
  await expect.element(page.getByText(selectedTitle(1), { exact: true })).toBeVisible()
  await tap(row('Cluck'))
  await expect.element(page.getByText(selectedTitle(2), { exact: true })).toBeVisible()
  await expect.element(row('Cluck')).toHaveAttribute('aria-selected', 'true')
  await expect.element(page.getByRole('toolbar', { name: SELECTION_ACTIONS })).toBeVisible()
})

it('replaces the tab bar on the phone and hides the round Record button', async () => {
  const db = openTestDb()
  await seedCatalog(db)
  await renderApp({ path: '/catalog', db, frame: PHONE })
  await expect.element(tabs()).toBeVisible()
  await expect.element(page.getByRole('button', { name: RECORD_LABEL })).toBeVisible()
  await startSelecting()
  await row('Forked Deer').click()

  const bar = page.getByRole('toolbar', { name: SELECTION_ACTIONS })
  await expect.element(bar).toBeVisible()
  await expect.element(bar.getByRole('button', { name: SET_STATUS })).toHaveTextContent(SET_STATUS)
  await expect
    .element(bar.getByRole('button', { name: MORE_ACTIONS }))
    .toHaveTextContent(MORE_CAPTION)
  await expect.element(tabs()).not.toBeInTheDocument()
  await expect.element(page.getByRole('button', { name: RECORD_LABEL })).not.toBeInTheDocument()

  await userEvent.keyboard('{Escape}')
  await expect.element(tabs()).toBeVisible()
  await expect.element(bar).not.toBeInTheDocument()
  await expect.element(page.getByRole('button', { name: RECORD_LABEL })).toBeVisible()
})

it('keeps the selection through a resize and drops a tune deleted under it', async () => {
  const db = openTestDb()
  const ids = await seedCatalog(db)
  await renderApp({ path: '/catalog', db, frame: WIDE })
  await expect.element(row('Forked Deer')).toBeVisible()
  await startSelecting()
  await row('Cluck').click()
  await row('Forked').click()
  await expect.element(page.getByText(selectedTitle(2), { exact: true })).toBeVisible()

  await page.viewport(PHONE.width, PHONE.height)
  await expect.element(page.getByRole('toolbar', { name: SELECTION_ACTIONS })).toBeVisible()
  await expect.element(page.getByText(selectedTitle(2), { exact: true })).toBeVisible()
  await expect.element(row('Cluck')).toHaveAttribute('aria-selected', 'true')

  // Another device deletes one of them, and the deletion arrives by sync.
  await pullDeletion(db, ids['Cluck Old Hen']!)
  await expect.element(page.getByText(selectedTitle(1), { exact: true })).toBeVisible()
  const more = page
    .getByRole('toolbar', { name: SELECTION_ACTIONS })
    .getByRole('button', { name: MORE_ACTIONS })
  await more.click()
  await expect.element(page.getByRole('menuitem', { name: archiveLabel(1, true) })).toBeVisible()
  // Escape closes the menu first and keeps the selection.
  await userEvent.keyboard('{Escape}')
  await expect.element(page.getByRole('menu')).not.toBeInTheDocument()
  await expect.element(page.getByText(selectedTitle(1), { exact: true })).toBeVisible()

  await more.click()
  await page.getByRole('menuitem', { name: archiveLabel(1, true) }).click()
  await expect.poll(() => archivedAt(db, ids['Forked Deer']!)).not.toBeNull()
  for (const title of ['Angeline the Baker', 'Cluck Old Hen', "Soldier's Joy"]) {
    expect(await archivedAt(db, ids[title]!)).toBeNull()
  }

  // A second selection still leaves by Escape.
  await startSelecting()
  await row('Angeline').click()
  await expect.element(page.getByText(selectedTitle(1), { exact: true })).toBeVisible()
  await userEvent.keyboard('{Escape}')
  await expect.element(tabs()).toBeVisible()
})

it.each([
  [
    'sets a typed date',
    async (calendar: Locator) => {
      await typeDate(calendar, { year: 2019, month: 3, day: 14 })
      await userEvent.keyboard('{Enter}')
    },
    '2019-03-14',
  ],
  [
    'clears a mixed date',
    (calendar: Locator) => calendar.getByRole('button', { name: CLEAR_DATE }).click(),
    null,
  ],
] as const)('%s on learned on for every selected tune', async (_, act, want) => {
  const db = openTestDb()
  const ids = await seedCatalog(db)
  const setLearnedOn = (title: string, learned_on: string) =>
    db.user_tunes.where('tune_id').equals(ids[title]!).modify({ learned_on })
  await setLearnedOn('Angeline the Baker', '2018-01-02')
  await setLearnedOn('Cluck Old Hen', '2018-05-06')
  await renderApp({ path: '/catalog', db, frame: WIDE })
  await expect.element(row('Forked Deer')).toBeVisible()
  await startSelecting()
  await row('Angeline').click()
  await row('Cluck').click()
  await page.getByRole('button', { name: EDIT_SELECTED, exact: true }).click()
  const sheet = page.getByRole('dialog', { name: editTunesTitle(2) })
  const learnedOnRow = sheet.getByRole('button', { name: new RegExp(DETAIL_LABELS.learned_on) })
  // Mixed reads once, in the row.
  await expect.element(learnedOnRow).toHaveTextContent(MIXED)
  expect(learnedOnRow.element().closest('section')?.textContent?.split(MIXED)).toHaveLength(2)
  await learnedOnRow.click()
  const calendar = page.getByRole('dialog', { name: DETAIL_LABELS.learned_on })
  await expect.element(calendar.getByRole('spinbutton').first()).toHaveFocus()
  await act(calendar)
  await expect.element(calendar).not.toBeInTheDocument()
  await sheet.getByRole('button', { name: SAVE_EDIT }).click()
  await expect.element(sheet).not.toBeInTheDocument()
  const learnedOn = async (title: string) =>
    (await db.user_tunes.where('tune_id').equals(ids[title]!).first())?.learned_on
  await expect.poll(() => learnedOn('Angeline the Baker')).toBe(want)
  expect(await learnedOn('Cluck Old Hen')).toBe(want)
})

it('edits only the fields touched, showing Mixed where the tunes disagree', async () => {
  const db = openTestDb()
  const ids = await seedCatalog(db)
  await renderApp({ path: '/catalog', db, frame: WIDE })
  await expect.element(row('Forked Deer')).toBeVisible()
  await startSelecting()
  await row('Angeline').click()
  await row('Cluck').click()
  await page.getByRole('button', { name: EDIT_SELECTED, exact: true }).click()

  const sheet = page.getByRole('dialog', { name: editTunesTitle(2) })
  await expect.element(sheet).toBeVisible()
  const mode = sheet.getByRole('button', { name: new RegExp(DETAIL_LABELS.mode) })
  await expect.element(mode).toHaveTextContent(MIXED)
  await expect.element(sheet.getByRole('button', { name: SAVE_EDIT })).toBeDisabled()

  await sheet.getByRole('button', { name: new RegExp(DETAIL_LABELS.time_signature) }).click()
  await page.getByRole('option', { name: '6/8' }).click()
  await sheet.getByRole('button', { name: SAVE_EDIT }).click()
  await expect.element(page.getByText(editedToast(2))).toBeVisible()
  const tuneOf = (id: string) => db.tunes.get(id)
  await expect.poll(async () => (await tuneOf(ids['Cluck Old Hen']!))?.time_signature).toBe('6/8')
  await expect
    .poll(async () => (await tuneOf(ids['Angeline the Baker']!))?.time_signature)
    .toBe('6/8')
  expect((await tuneOf(ids['Cluck Old Hen']!))?.modes).toEqual(['dorian'])
  expect((await tuneOf(ids['Angeline the Baker']!))?.modes).toEqual(['major'])
  expect((await tuneOf(ids['Forked Deer']!))?.time_signature).not.toBe('6/8')
})

it('types into a Mixed suggested row, and Mixed puts it back', async () => {
  const db = openTestDb()
  const ids = await seedCatalog(db)
  await db.tunes.update(ids['Angeline the Baker']!, { part_structure: 'AABB' })
  await db.tunes.update(ids['Cluck Old Hen']!, { part_structure: 'AB' })
  await renderApp({ path: '/catalog', db, frame: WIDE })
  await expect.element(row('Forked Deer')).toBeVisible()
  await startSelecting()
  await row('Angeline').click()
  await row('Cluck').click()
  await page.getByRole('button', { name: EDIT_SELECTED, exact: true }).click()

  const sheet = page.getByRole('dialog', { name: editTunesTitle(2) })
  const save = sheet.getByRole('button', { name: SAVE_EDIT })
  const parts = sheet.getByRole('combobox', { name: DETAIL_LABELS.part_structure })
  await expect.element(parts).toHaveValue('')
  await expect.element(parts).toHaveAttribute('placeholder', MIXED)
  await parts.click()
  await userEvent.keyboard('AABBCCDD')
  await expect.element(parts).toHaveValue('AABBCCDD')
  await userEvent.keyboard('{Tab}')
  await expect.element(save).toBeEnabled()

  await parts.click()
  await page.getByRole('option', { name: MIXED, exact: true }).click()
  await expect.element(parts).toHaveValue('')
  await expect.element(parts).toHaveAttribute('placeholder', MIXED)
  await expect.element(save).toBeDisabled()

  // Typed, then deleted, the row empties every tune's parts.
  await parts.fill('A')
  await parts.clear()
  await userEvent.keyboard('{Tab}')
  await expect.element(parts).toHaveValue('')
  await expect.element(parts).not.toHaveAttribute('placeholder')
  await expect.element(save).toBeEnabled()
  await save.click()
  await expect.element(page.getByText(editedToast(2))).toBeVisible()
  await expect
    .poll(async () => (await db.tunes.get(ids['Angeline the Baker']!))?.part_structure)
    .toBeNull()
  expect((await db.tunes.get(ids['Cluck Old Hen']!))?.part_structure).toBeNull()
})

it.each([
  {
    case: 'keeps a name a sync adds while the editor is open',
    synced: { angeline: ['A', 'B', 'E'], cluck: ['A', 'C', 'E'] },
    added: 'D',
    row: 'D',
    angeline: ['B', 'E', 'D'],
    cluck: ['C', 'E', 'D'],
  },
  {
    case: 'removes a shown name a sync took off one tune while the editor is open',
    synced: { angeline: ['A', 'B'], cluck: ['C'] },
    added: null,
    row: NOT_SET,
    angeline: ['B'],
    cluck: ['C'],
  },
])(
  'edits the composers every selected tune showed, and $case',
  async ({ synced, added, row: rowValue, angeline, cluck }) => {
    const db = openTestDb()
    const ids = await seedCatalog(db)
    await db.tunes.update(ids['Angeline the Baker']!, { composer_names: ['A', 'B'] })
    await db.tunes.update(ids['Cluck Old Hen']!, { composer_names: ['A', 'C'] })
    await renderApp({ path: '/catalog', db, frame: WIDE })
    await expect.element(row('Forked Deer')).toBeVisible()
    await startSelecting()
    await row('Angeline').click()
    await row('Cluck').click()
    await page.getByRole('button', { name: EDIT_SELECTED, exact: true }).click()

    const sheet = page.getByRole('dialog', { name: editTunesTitle(2) })
    const composerRow = sheet.getByRole('button', {
      name: new RegExp(`^${DETAIL_LABELS.composer},`),
    })
    await expect.element(composerRow).toHaveAccessibleName(`${DETAIL_LABELS.composer}, A`)
    await composerRow.click()
    const composers = page.getByRole('dialog', { name: DETAIL_LABELS.composer })
    await expect
      .element(composers.getByRole('group', { name: DETAIL_LABELS.composer }))
      .toHaveTextContent('A')
    expect(composers.getByRole('button', { name: removeName('B') }).query()).toBeNull()
    expect(composers.getByText(MIXED).query()).toBeNull()
    await db.tunes.update(ids['Angeline the Baker']!, { composer_names: synced.angeline })
    await db.tunes.update(ids['Cluck Old Hen']!, { composer_names: synced.cluck })
    await composers.getByRole('button', { name: removeName('A') }).click()
    if (added) {
      await composers.getByRole('textbox', { name: NAME_LABEL }).fill(added)
      await userEvent.keyboard('{Enter}')
    }
    // A press outside the editor closes it and keeps its names.
    await pressPage({ position: { x: 5, y: 5 } })
    await expect.element(composers).not.toBeInTheDocument()
    await expect.element(composerRow).toHaveAccessibleName(`${DETAIL_LABELS.composer}, ${rowValue}`)
    await sheet.getByRole('button', { name: SAVE_EDIT }).click()
    await expect.element(page.getByText(editedToast(2))).toBeVisible()
    const composerNames = async (title: string) => (await db.tunes.get(ids[title]!))?.composer_names
    await expect.poll(() => composerNames('Angeline the Baker')).toEqual(angeline)
    expect(await composerNames('Cluck Old Hen')).toEqual(cluck)
  },
)

it.each(['field', 'chevron'] as const)(
  'never picks a tuning on a press that began on the %s, and keeps the list open',
  async (start) => {
    const db = openTestDb()
    await seedCatalog(db)
    await setInstruments(db, 'user_1', ['violin'])
    await renderApp({ path: '/catalog', db, frame: PHONE })
    await expect.element(row('Forked Deer')).toBeVisible()
    await startSelecting()
    await row('Angeline').click()
    await row('Cluck').click()
    await page.getByRole('button', { name: EDIT_SELECTED, exact: true }).click()
    const sheet = page.getByRole('dialog', { name: editTunesTitle(2) })
    const field = sheet.getByRole('combobox', { name: /Violin Tuning/ })
    const pressed =
      start === 'field' ? field : sheet.getByRole('button', { name: /^Show suggestions Violin/ })
    const option = page.getByRole('option', { name: 'Cross A (AEAE)', exact: true })
    // The press opens the list as it starts, and lifts over an option, as a fast click does
    // when the list opens under the pointer.
    await userEvent.dragAndDrop(pressed, option)
    await expect.element(field).toHaveValue('')
    await expect.element(field).toHaveAttribute('aria-expanded', 'true')
    await expect.element(option).toHaveAttribute('aria-selected', 'false')
  },
)

/** Thursday jam holds three tunes. */
async function seedList(db: CrosstuneDb) {
  const titles = ["Soldier's Joy", 'Cluck Old Hen', 'Forked Deer']
  const slug = (title: string) => title.toLowerCase().replace(/[^a-z]+/g, '-')
  await db.tunes.bulkPut(titles.map((title) => tuneRow(slug(title), title, { key: 'D' })))
  await db.user_tunes.bulkPut(titles.map((title) => userTuneRow(`u-${slug(title)}`, slug(title))))
  await db.lists.put({
    id: 'l1',
    created_at: AT,
    updated_at: AT,
    deleted_at: null,
    server_seq: 0,
    name: 'Thursday jam',
    position: 0,
  })
  await db.list_items.bulkPut(
    titles.map((title, position) => ({
      id: `l1-${slug(title)}`,
      created_at: AT,
      updated_at: AT,
      deleted_at: null,
      server_seq: 0,
      list_id: 'l1',
      user_tune_id: `u-${slug(title)}`,
      position,
    })),
  )
}

const listItems = async (db: CrosstuneDb) =>
  (await db.list_items.where('list_id').equals('l1').toArray()).filter((i) => !i.deleted_at)

it('removes three tunes from a list together, with Undo', async () => {
  const db = openTestDb()
  await seedList(db)
  await renderApp({ path: '/lists/l1', db, frame: WIDE })
  await expect.element(row('Forked Deer')).toBeVisible()
  await startSelecting()
  await page.getByRole('button', { name: SELECT_ALL }).click()
  await expect.element(page.getByText(selectedTitle(3), { exact: true })).toBeVisible()

  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: removeFromListLabel(3) }).click()
  await expect.element(page.getByText(removedFromListToast(3, 'Thursday jam'))).toBeVisible()
  await expect.element(page.getByText(EMPTY_LIST_TITLE)).toBeVisible()
  await expect.poll(async () => (await listItems(db)).length).toBe(0)

  await page.getByRole('button', { name: UNDO }).click()
  await expect.poll(async () => (await listItems(db)).length).toBe(3)
  await expect.element(row('Forked Deer')).toBeVisible()
})

it("adds the tune page's tune to a list from the picker", async () => {
  const db = openTestDb()
  const ids = await seedCatalog(db)
  const listId = await createList(db, 'Thursday jam')
  await renderApp({ path: `/catalog/${ids['Forked Deer']}`, db, frame: WIDE })
  const tunePage = page.getByRole('main', { name: TUNE })
  const lists = tunePage.getByRole('region', { name: LISTS_GROUP })
  const more = tunePage.getByRole('button', { name: MORE_ACTIONS })
  await expect.element(more).toBeVisible()
  // A tune in no list has no Lists section until it joins one.
  expect(lists.query()).toBeNull()
  await more.click()
  await page.getByRole('menuitem', { name: ADD_TO_LIST }).click()

  const picker = page.getByRole('dialog', { name: ADD_TO_LIST_TITLE })
  await expect.element(picker).toBeVisible()
  // A list that holds none of the tune carries no note, so its name is the whole label.
  const jam = picker.getByRole('option', { name: 'Thursday jam', exact: true })
  await expect.element(jam).toBeVisible()
  await jam.click()
  await expect.element(picker).not.toBeInTheDocument()
  await expect.poll(async () => await db.list_items.where('list_id').equals(listId).count()).toBe(1)
  await expect.element(lists.getByRole('link', { name: 'Thursday jam' })).toBeVisible()
})
