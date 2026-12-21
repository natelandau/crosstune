import { act } from '@testing-library/react'
import { useLayoutEffect, useState, type ReactNode } from 'react'
import { page, userEvent, type Locator } from 'vitest/browser'
import { describe, expect, it, onTestFinished, vi } from 'vitest'
import type { PullRow } from '../../api/types'
import { destination } from '../../layout/destinations'
import { RECORD_LABEL, TAB_BAR } from '../../layout/tabs'
import { createList } from '../../commands/lists'
import { setInstruments } from '../../commands/settings'
import { createTune } from '../../commands/tunes'
import { STATUSES } from '../../api/vocabulary'
import { STATUS_LABELS } from '../../constants'
import type { CrosstuneDb } from '../../db/schema'
import { ADD_TO_LIST } from '../lists/listPickerCopy'
import { EMPTY_LIST_TITLE } from '../lists/listsCopy'
import {
  archiveLabel,
  deleteTunesLabel,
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

import { center, drag, dragThrough, fire, holdTouch, longPress, tap } from '../../test/gestures'
import { onPlatform } from '../../test/platform'
import { manualFrames } from '../../test/manualFrames'
import { renderWithProviders } from '../../test/render'
import { scrollerOf } from '../../test/scroller'
import type { FrameSource } from '../../ui/edgeScroll'
import { Row } from '../../ui/Row'
import { RowList } from '../../ui/RowList'
import { useSelectionMode, type SelectionMode } from './useSelectionMode'
import { typeDate } from '../../test/dateField'
import { CLEAR_DATE } from '../../ui/partialDate'
import { renderApp } from '../../test/renderApp'
import { TUNE } from '../tune/tunePageCopy'
import { UNDO } from '../../ui/Toast'
import { FILTERS } from '../../ui/filterCopy'
import { SEARCH_TUNES, TUNE_LIST, SELECT_TUNES } from '../catalog/catalogCopy'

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

/** @param within Holds the list's More button; the tune page open beside a list has one too. */
async function startSelecting(within: Pick<typeof page, 'getByRole'> = page) {
  await within.getByRole('button', { name: MORE_ACTIONS }).click()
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

it("ends selecting on the browser's Back, and leaves the page on the next one", async () => {
  const db = openTestDb()
  await seedCatalog(db)
  const { router } = await renderApp({ path: '/lists', db, frame: PHONE })
  await router.navigate('/catalog')
  await expect.element(row('Forked Deer')).toBeVisible()
  await startSelecting()
  await row('Forked').click()
  await expect.element(page.getByText(selectedTitle(1), { exact: true })).toBeVisible()
  const at = () => router.state.location.pathname

  await router.navigate(-1)
  await expect
    .element(page.getByRole('button', { name: DONE, exact: true }))
    .not.toBeInTheDocument()
  expect(at()).toBe('/catalog')

  await router.navigate(-1)
  await expect.poll(at).toBe('/lists')
})

it('keeps the address and the screen in step through two quick Backs while selecting', async () => {
  const db = openTestDb()
  await seedCatalog(db)
  const { router } = await renderApp({ path: '/lists', db, frame: PHONE, browserHistory: true })
  await router.navigate('/recordings')
  await router.navigate('/catalog')
  await expect.element(row('Forked Deer')).toBeVisible()
  await startSelecting()
  await row('Forked').click()
  await expect.element(page.getByText(selectedTitle(1), { exact: true })).toBeVisible()

  const steps: string[] = []
  const onStep = () => steps.push(window.location.pathname)
  window.addEventListener('popstate', onStep)
  onTestFinished(() => window.removeEventListener('popstate', onStep))
  window.history.back()
  window.history.back()
  await expect
    .element(page.getByRole('button', { name: DONE, exact: true }))
    .not.toBeInTheDocument()
  // Both steps, and the one that puts the held step back.
  await expect.poll(() => steps.length).toBe(3)
  await expect.poll(() => router.state.location.pathname).toBe(window.location.pathname)
  expect(router.state.navigation.state).toBe('idle')

  // The next Back is an ordinary one.
  const before = window.location.pathname
  window.history.back()
  await expect.poll(() => window.location.pathname).not.toBe(before)
  await expect.poll(() => router.state.location.pathname).toBe(window.location.pathname)
})

it.each([
  ['ends selecting when a tune page covers the list', PHONE, 0],
  ['keeps selecting when a tune page opens beside the list', WIDE, 1],
] as const)('%s', async (_, frame, left) => {
  const db = openTestDb()
  const ids = await seedCatalog(db)
  const { router } = await renderApp({ path: '/catalog', db, frame })
  await expect.element(row('Forked Deer')).toBeVisible()
  await startSelecting()
  await row('Forked').click()
  await expect.element(page.getByText(selectedTitle(1), { exact: true })).toBeVisible()
  const done = page.getByRole('button', { name: DONE, exact: true })

  await router.navigate(`/catalog/${ids['Cluck Old Hen']}`)
  await expect.element(page.getByRole('heading', { name: 'Cluck Old Hen' })).toBeVisible()
  await expect.poll(() => done.elements().length).toBe(left)
  if (left > 0) return
  await router.navigate(-1)
  await expect.poll(() => router.state.location.pathname).toBe('/catalog')
  await expect.element(row('Forked Deer')).toBeVisible()
  expect(done.query()).toBeNull()
})

it('holds Back while the edit sheet has unsaved edits, and closes it without any', async () => {
  const db = openTestDb()
  await seedCatalog(db)
  const { router } = await renderApp({ path: '/lists', db, frame: PHONE })
  await router.navigate('/catalog')
  await expect.element(row('Forked Deer')).toBeVisible()
  const sheet = page.getByRole('dialog', { name: editTunesTitle(1) })
  const save = sheet.getByRole('button', { name: SAVE_EDIT })
  const openSheet = async () => {
    await startSelecting()
    await row('Forked').click()
    await page.getByRole('button', { name: EDIT_SELECTED, exact: true }).click()
    await expect.element(save).toBeDisabled()
  }
  const at = () => router.state.location.pathname

  await openSheet()
  await router.navigate(-1)
  await expect.element(sheet).not.toBeInTheDocument()
  expect(at()).toBe('/catalog')

  await openSheet()
  await sheet.getByRole('button', { name: new RegExp(DETAIL_LABELS.time_signature) }).click()
  await page.getByRole('option', { name: '6/8' }).click()
  await expect.element(save).toBeEnabled()
  await router.navigate(-1)
  // A frame for the sheet to begin closing, were it to.
  await new Promise(requestAnimationFrame)
  await expect.element(save).toBeEnabled()
  expect(at()).toBe('/catalog')
  await save.click()
  await expect.element(page.getByText(editedToast(1))).toBeVisible()
})

it('leaves for a page a link opens while selecting', async () => {
  const db = openTestDb()
  await seedCatalog(db)
  const { router } = await renderApp({ path: '/catalog', db, frame: WIDE })
  await expect.element(row('Forked Deer')).toBeVisible()
  await startSelecting()
  await page.getByRole('link', { name: destination('lists').label, exact: true }).click()
  await expect.poll(() => router.state.location.pathname).toBe('/lists')
})

it('closes the page of an open tune deleted while selecting, and selects on', async () => {
  const db = openTestDb()
  const ids = await seedCatalog(db)
  const { router } = await renderApp({ path: '/catalog', db, frame: WIDE })
  await row('Cluck').click()
  const at = () => router.state.location.pathname
  await expect.poll(at).toBe(`/catalog/${ids['Cluck Old Hen']}`)
  await expect.element(page.getByRole('heading', { name: 'Cluck Old Hen' })).toBeVisible()
  await startSelecting(page.getByRole('region', { name: destination('catalog').label }))
  await row('Forked').click()
  await expect.element(page.getByText(selectedTitle(1), { exact: true })).toBeVisible()

  await pullDeletion(db, ids['Cluck Old Hen']!)
  await expect.poll(at).toBe('/catalog')
  await expect.element(page.getByText(selectedTitle(1), { exact: true })).toBeVisible()
})

it.each([
  ['Done', () => page.getByRole('button', { name: DONE, exact: true }).click()],
  [
    "Archive in a selected row's menu",
    async () => {
      await row('Tune 14').click({ button: 'right' })
      await page.getByRole('menuitem', { name: /^Archive/ }).click()
    },
  ],
] as const)('keeps the scroll as %s returns focus to the list', async (_, leave) => {
  const db = openTestDb()
  await db.tunes.bulkPut(
    Array.from({ length: 80 }, (_, index) => tuneRow(`t${index}`, `Tune ${index + 10}`)),
  )
  await db.user_tunes.bulkPut(
    Array.from({ length: 80 }, (_, index) => userTuneRow(`u${index}`, `t${index}`)),
  )
  await renderApp({ path: '/catalog', db, frame: WIDE })
  await expect.element(row('Tune 12')).toBeVisible()
  const scroller = scrollerOf(tunes().element())!
  await row('Tune 14').click({ modifiers: ['ControlOrMeta'] })
  await expect.element(page.getByText(selectedTitle(1), { exact: true })).toBeVisible()
  await leave()
  await expect.poll(() => tunes().element().contains(document.activeElement)).toBe(true)
  expect(scroller.scrollTop).toBe(0)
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

describe('clicks and keys on rows', () => {
  /** The catalog on a Mac, with the tune titled `open` beside the list when given. */
  async function showCatalog(open?: string) {
    onPlatform('MacIntel')
    const db = openTestDb()
    const ids = await seedCatalog(db)
    const path = open ? `/catalog/${ids[open]}` : '/catalog'
    const { router } = await renderApp({ path, db, frame: WIDE })
    await expect.element(row("Soldier's Joy")).toBeVisible()
    if (open) await expect.element(row(open)).toHaveAttribute('aria-selected', 'true')
    return { path, at: () => router.state.location.pathname, db, ids }
  }

  /** The first word of every selected row's title. */
  const selectedRows = () =>
    tunes()
      .getByRole('row', { selected: true })
      .elements()
      .map((element) => element.querySelector('[data-row-title]')?.textContent?.split(' ')[0])
  const count = (n: number) => page.getByText(selectedTitle(n), { exact: true })
  const more = () => page.getByRole('button', { name: MORE_ACTIONS })
  const done = () => page.getByRole('button', { name: DONE, exact: true })
  /**
   * Presses a row with Control held, ending as the platform's browser does. Sent by hand, since a
   * real one opens the menu on a Mac host and clicks on any other.
   */
  const controlClick = (title: string, ending: 'click' | 'contextmenu') => {
    const target = row(title).element().querySelector('[data-row-title]')!
    const box = target.getBoundingClientRect()
    const at = { x: box.left + 4, y: box.top + 4 }
    // With pressure, since React Aria takes a press without any for a screen reader's.
    fire(target, 'pointerdown', at, 'mouse', { ctrlKey: true, pressure: 0.5 })
    for (const type of ['mousedown', ending]) {
      target.dispatchEvent(
        new MouseEvent(type, {
          bubbles: true,
          cancelable: true,
          ctrlKey: true,
          detail: 1,
          clientX: at.x,
          clientY: at.y,
        }),
      )
    }
  }
  /** The menu for the whole selection, which its count names. */
  const selectionMenu = (n: number) => page.getByRole('menu', { name: selectedTitle(n) })
  const menuItems = () =>
    page
      .getByRole('menuitem')
      .elements()
      .map((element) => element.textContent)
  const focusRow = async (title: string) => {
    ;(row(title).element() as HTMLElement).focus()
    await expect.element(row(title)).toHaveFocus()
  }
  const shiftDown = () => userEvent.keyboard('{Shift>}{ArrowDown}{/Shift}')
  const shiftUp = () => userEvent.keyboard('{Shift>}{ArrowUp}{/Shift}')
  const commandA = () => userEvent.keyboard('{Meta>}a{/Meta}')

  it('starts selecting with the open tune and the clicked one', async () => {
    const { path, at } = await showCatalog('Angeline the Baker')
    await row('Forked').click({ modifiers: ['Meta'] })
    await expect.element(count(2)).toBeVisible()
    await expect.poll(selectedRows).toEqual(['Angeline', 'Forked'])
    expect(at()).toBe(path)
  })

  it('starts selecting with Ctrl-click where Ctrl is the command key', async () => {
    const { path, at } = await showCatalog()
    onPlatform('Linux x86_64')
    controlClick('Forked', 'click')
    await expect.poll(selectedRows).toEqual(['Forked'])
    await expect.element(count(1)).toBeVisible()
    expect(at()).toBe(path)
  })

  it('replaces the last range on a second Shift-click', async () => {
    const { path, at } = await showCatalog()
    await row('Forked').click({ modifiers: ['Meta'] })
    await row('Soldier').click({ modifiers: ['Shift'] })
    await expect.poll(selectedRows).toEqual(['Forked', "Soldier's"])
    await row('Cluck').click({ modifiers: ['Shift'] })
    await expect.poll(selectedRows).toEqual(['Cluck', 'Forked'])
    expect(getSelection()?.toString()).toBe('')
    expect(at()).toBe(path)
  })

  it('opens the menu and selects nothing on Control-click on a Mac', async () => {
    const { path, at } = await showCatalog('Angeline the Baker')
    // The browser asks for the menu on the way down, and sends no click.
    controlClick('Forked', 'contextmenu')
    const select = page.getByRole('menuitem', { name: SELECT, exact: true })
    await expect.element(select).toBeVisible()
    expect(at()).toBe(path)
    await expect.element(done()).not.toBeInTheDocument()

    // Nor does it change a selection that is on.
    await select.click()
    await expect.element(count(1)).toBeVisible()
    controlClick('Cluck', 'contextmenu')
    await expect.poll(selectedRows).toEqual(['Forked'])
    controlClick('Forked', 'contextmenu')
    await expect.element(selectionMenu(1)).toBeVisible()
    expect(selectedRows()).toEqual(['Forked'])
  })

  it('extends with Shift and the arrow keys', async () => {
    const { path, at } = await showCatalog()
    await focusRow('Cluck')
    await shiftDown()
    await expect.element(row('Forked')).toHaveFocus()
    await shiftDown()
    await expect.poll(selectedRows).toEqual(['Cluck', 'Forked', "Soldier's"])
    await expect.element(row('Soldier')).toHaveFocus()
    await shiftUp()
    await expect.poll(selectedRows).toEqual(['Cluck', 'Forked'])
    await expect.element(row('Forked')).toHaveFocus()
    expect(at()).toBe(path)
  })

  it('keeps the open tune open as Shift and an arrow key start selecting', async () => {
    const { path, at } = await showCatalog('Angeline the Baker')
    await focusRow('Forked')
    await shiftDown()
    await expect.poll(selectedRows).toEqual(['Angeline', 'Forked', "Soldier's"])
    await expect.element(row('Soldier')).toHaveFocus()
    expect(at()).toBe(path)
  })

  it('selects all from the list, and leaves a search field its own keys', async () => {
    await showCatalog()
    await focusRow('Cluck')
    await commandA()
    await expect.element(count(4)).toBeVisible()
    await userEvent.keyboard('{Escape}')
    await expect.element(done()).not.toBeInTheDocument()

    await page.getByRole('searchbox', { name: SEARCH_TUNES }).click()
    await commandA()
    await shiftDown()
    await expect.element(done()).not.toBeInTheDocument()

    await page.getByRole('button', { name: FILTERS, exact: true }).click()
    const sheet = page.getByRole('dialog', { name: FILTERS })
    await expect.element(sheet).toBeVisible()
    await commandA()
    await shiftDown()
    await userEvent.keyboard('{Escape}')
    await expect.element(sheet).not.toBeInTheDocument()
    await expect.element(more()).toBeVisible()
    await expect.element(done()).not.toBeInTheDocument()
  })

  it('ends when the last row a click selected is removed', async () => {
    const { path, at } = await showCatalog()
    for (const modifiers of [['Meta'], []] as const) {
      await row('Cluck').click({ modifiers: ['Meta'] })
      await expect.element(count(1)).toBeVisible()
      await row('Cluck').click({ modifiers: [...modifiers] })
      await expect.element(more()).toBeVisible()
      await expect.element(done()).not.toBeInTheDocument()
      expect(at()).toBe(path)
    }
  })

  it('selects only the row whose hover checkbox is clicked, beside an open tune', async () => {
    onTestFinished(() => userEvent.unhover(document.body))
    const { path, at } = await showCatalog('Angeline the Baker')
    await row('Forked').hover()
    const mark = row('Forked').element().querySelector('[data-selection-mark]')!
    await page.elementLocator(mark).click()
    await expect.element(count(1)).toBeVisible()
    await expect.poll(selectedRows).toEqual(['Forked'])
    expect(at()).toBe(path)
  })

  it('returns focus to the list a click started selecting in', async () => {
    await showCatalog()
    await row('Cluck').click({ modifiers: ['Meta'] })
    await done().click()
    await expect.element(row('Cluck')).toHaveFocus()
  })

  it('opens one menu for every selected tune', async () => {
    const { db, ids } = await showCatalog()
    await row('Angeline').click({ modifiers: ['Meta'] })
    await row('Forked').click({ modifiers: ['Meta'] })
    await expect.element(count(2)).toBeVisible()
    await more().click()
    await expect.element(page.getByRole('menu')).toBeVisible()
    const barItems = menuItems()
    await userEvent.keyboard('{Escape}')
    await expect.element(page.getByRole('menu')).not.toBeInTheDocument()

    await row('Forked').click({ button: 'right' })
    await expect.element(selectionMenu(2)).toBeVisible()
    expect(menuItems()).toEqual([SET_STATUS, EDIT_SELECTED, ADD_TO_LIST, ...barItems])
    expect(selectedRows()).toEqual(['Angeline', 'Forked'])
    await page.getByRole('menuitem', { name: archiveLabel(2, true) }).click()
    await expect.poll(() => archivedAt(db, ids['Angeline the Baker']!)).not.toBeNull()
    await expect.poll(() => archivedAt(db, ids['Forked Deer']!)).not.toBeNull()
    await expect.element(done()).not.toBeInTheDocument()
    // The archived rows left the list, so the focus goes to one that stayed.
    await expect.poll(() => tunes().element().contains(document.activeElement)).toBe(true)

    await page.getByRole('button', { name: UNDO }).click()
    await expect.poll(() => archivedAt(db, ids['Angeline the Baker']!)).toBeNull()
    await expect.poll(() => archivedAt(db, ids['Forked Deer']!)).toBeNull()
  })

  it('sets a status from its submenu by keyboard', async () => {
    const { db, ids } = await showCatalog()
    await row('Angeline').click({ modifiers: ['Meta'] })
    await row('Forked').click({ modifiers: ['Meta'] })
    await expect.element(count(2)).toBeVisible()
    await userEvent.keyboard('{Shift>}{F10}{/Shift}')
    await expect.element(page.getByRole('menuitem', { name: SET_STATUS })).toHaveFocus()
    await userEvent.keyboard('{ArrowRight}')
    const first = page.getByRole('menuitem', { name: STATUS_LABELS[STATUSES[0]] })
    await expect.element(first).toHaveFocus()
    const known = page.getByRole('menuitem', { name: STATUS_LABELS.known, exact: true })
    for (let at = 0; at < STATUSES.indexOf('known'); at += 1) {
      await userEvent.keyboard('{ArrowDown}')
    }
    await expect.element(known).toHaveFocus()
    await userEvent.keyboard('{Enter}')
    await expect.poll(() => statusOf(db, ids['Angeline the Baker']!)).toBe('known')
    await expect.poll(() => statusOf(db, ids['Forked Deer']!)).toBe('known')
    await expect.element(done()).not.toBeInTheDocument()
    await expect.poll(() => tunes().element().contains(document.activeElement)).toBe(true)
  })

  it.each([EDIT_SELECTED, ADD_TO_LIST])(
    'returns focus to the list once the sheet of %s closes',
    async (action) => {
      await showCatalog()
      await row('Angeline').click({ modifiers: ['Meta'] })
      await row('Forked').click({ modifiers: ['Meta'] })
      await row('Forked').click({ button: 'right' })
      await page.getByRole('menuitem', { name: action }).click()
      const sheet = page.getByRole('dialog')
      await expect.element(sheet).toBeVisible()
      await expect.poll(() => sheet.element().contains(document.activeElement)).toBe(true)
      await userEvent.keyboard('{Escape}')
      await expect.element(sheet).not.toBeInTheDocument()
      await expect.poll(() => tunes().element().contains(document.activeElement)).toBe(true)
      expect(selectedRows()).toEqual(['Angeline', 'Forked'])
    },
  )

  it('opens it from the keyboard, and not on an unselected row', async () => {
    await showCatalog()
    await row('Angeline').click({ modifiers: ['Meta'] })
    await row('Forked').click({ modifiers: ['Meta'] })
    await expect.element(count(2)).toBeVisible()
    await userEvent.keyboard('{Shift>}{F10}{/Shift}')
    await expect.element(selectionMenu(2)).toBeVisible()
    await userEvent.keyboard('{Escape}')
    await expect.element(page.getByRole('menu')).not.toBeInTheDocument()
    await expect.element(row('Forked')).toHaveFocus()
    expect(selectedRows()).toEqual(['Angeline', 'Forked'])

    await row('Cluck').click({ button: 'right' })
    await focusRow('Cluck')
    const key = new KeyboardEvent('keydown', {
      key: 'ContextMenu',
      bubbles: true,
      cancelable: true,
    })
    row('Cluck').element().dispatchEvent(key)
    // Left to the browser.
    expect(key.defaultPrevented).toBe(false)
    expect(page.getByRole('menu').query()).toBeNull()
    expect(selectedRows()).toEqual(['Angeline', 'Forked'])
  })

  it('keeps the menu and the focus when a selected tune is deleted under it', async () => {
    const { db, ids } = await showCatalog()
    await row('Angeline').click({ modifiers: ['Meta'] })
    await row('Forked').click({ modifiers: ['Meta'] })
    await expect.element(count(2)).toBeVisible()
    const inList = () => tunes().element().contains(document.activeElement)

    await row('Forked').click({ button: 'right' })
    await expect.element(selectionMenu(2)).toBeVisible()
    await pullDeletion(db, ids['Forked Deer']!)
    // The menu now acts on the tune that is left.
    await expect.element(selectionMenu(1)).toBeVisible()
    await userEvent.keyboard('{Escape}')
    await expect.element(page.getByRole('menu')).not.toBeInTheDocument()
    await expect.poll(inList).toBe(true)
    expect(selectedRows()).toEqual(['Angeline'])

    // With nothing left to act on, it closes, and does not come back with the next selection.
    await row('Angeline').click({ button: 'right' })
    await expect.element(selectionMenu(1)).toBeVisible()
    await pullDeletion(db, ids['Angeline the Baker']!)
    await expect.element(page.getByRole('menu')).not.toBeInTheDocument()
    await expect.poll(inList).toBe(true)
    await row('Cluck').click({ modifiers: ['Meta'] })
    await expect.element(count(1)).toBeVisible()
    expect(page.getByRole('menu').query()).toBeNull()
  })

  it("removes a list's selected tunes from its menu", async () => {
    onPlatform('MacIntel')
    const db = openTestDb()
    await seedList(db)
    await renderApp({ path: '/lists/l1', db, frame: WIDE })
    await row('Forked').click({ modifiers: ['Meta'] })
    await row('Soldier').click({ modifiers: ['Meta'] })
    await row('Forked').click({ button: 'right' })
    await page.getByRole('menuitem', { name: removeFromListLabel(2) }).click()
    await expect
      .poll(async () => (await listItems(db)).map((item) => item.user_tune_id))
      .toEqual(['u-cluck-old-hen'])
    await expect.element(done()).not.toBeInTheDocument()
  })

  it('opens nothing from a touch hold on a selected row', async () => {
    const db = openTestDb()
    await seedCatalog(db)
    await renderApp({ path: '/catalog', db, frame: PHONE, density: 'touch' })
    await expect.element(row('Forked')).toBeVisible()
    await startSelecting()
    await tap(row('Forked'))
    await expect.element(row('Forked')).toHaveAttribute('aria-selected', 'true')
    await longPress(row('Forked'))
    // The lift is a plain press, which takes the row out of the selection.
    await expect.element(row('Forked')).toHaveAttribute('aria-selected', 'false')
    expect(page.getByRole('dialog').query()).toBeNull()
    expect(page.getByRole('menu').query()).toBeNull()
  })

  it('opens it as a sheet from a mouse on a touch layout', async () => {
    const db = openTestDb()
    const ids = await seedCatalog(db)
    await renderApp({ path: '/catalog', db, frame: PHONE, density: 'touch' })
    await expect.element(row('Forked')).toBeVisible()
    await startSelecting()
    await tap(row('Angeline'))
    await expect.element(row('Angeline')).toHaveAttribute('aria-selected', 'true')
    await tap(row('Forked'))
    await expect.poll(selectedRows).toEqual(['Angeline', 'Forked'])

    await row('Forked').click({ button: 'right' })
    const sheet = page.getByRole('dialog', { name: selectedTitle(2) })
    await expect.element(sheet).toBeVisible()
    expect(menuItems()).toEqual([
      SET_STATUS,
      EDIT_SELECTED,
      ADD_TO_LIST,
      archiveLabel(2, true),
      deleteTunesLabel(2),
    ])
    await sheet.getByRole('menuitem', { name: archiveLabel(2, true) }).click()
    await expect.poll(() => archivedAt(db, ids['Angeline the Baker']!)).not.toBeNull()
    await expect.poll(() => archivedAt(db, ids['Forked Deer']!)).not.toBeNull()
    await expect.element(sheet).not.toBeInTheDocument()
    // The row it opened from left the list, which keeps the focus.
    await expect.element(row('Forked')).not.toBeInTheDocument()
    await expect.poll(() => tunes().element().contains(document.activeElement)).toBe(true)
  })
})

describe('dragging along the marks', () => {
  const markOf = (target: Locator) =>
    page.elementLocator(target.element().querySelector('[data-selection-mark]')!)
  describe('in the catalog', () => {
    async function showSelecting(density: 'touch' | 'pointer' = 'touch') {
      const db = openTestDb()
      await seedCatalog(db)
      await renderApp({ path: '/catalog', db, frame: PHONE, density })
      await expect.element(row("Soldier's Joy")).toBeVisible()
      await startSelecting()
      await expect.element(page.getByRole('toolbar', { name: SELECTION_ACTIONS })).toBeVisible()
    }
    const titles = ['Angeline', 'Cluck', 'Forked', 'Soldier']
    const selected = () =>
      titles.filter((title) => row(title).element().getAttribute('aria-selected') === 'true')
    /** How far down the mark of `to` is from the mark of `from`. */
    const between = (from: string, to: string) => ({
      x: 0,
      y: center(markOf(row(to)).element()).y - center(markOf(row(from)).element()).y,
    })

    it('selects the rows a finger passes along the marks', async () => {
      await showSelecting()
      const finger = holdTouch(markOf(row('Angeline')))
      finger.moveTo(center(markOf(row('Soldier')).element()))
      await expect.poll(selected).toEqual(titles)
      finger.moveTo(center(markOf(row('Forked')).element()))
      await expect.poll(selected).toEqual(['Angeline', 'Cluck', 'Forked'])
      finger.lift()
      await tap(markOf(row('Cluck')))
      await expect.poll(selected).toEqual(['Angeline', 'Forked'])
    })

    it('removes rows when the drag starts on a selected one', async () => {
      await showSelecting()
      for (const title of ['Cluck', 'Soldier']) {
        await tap(markOf(row(title)))
        await expect.element(row(title)).toHaveAttribute('aria-selected', 'true')
      }
      await dragThrough(markOf(row('Soldier')), [between('Soldier', 'Forked')])
      await expect.poll(selected).toEqual(['Cluck'])
    })

    it('leaves a drag from a title, and a tap on a mark, alone', async () => {
      await showSelecting()
      const title = page.elementLocator(
        row('Angeline').element().querySelector('[data-row-title]')!,
      )
      await drag(title, 0, between('Angeline', 'Forked').y, { liftUnderFinger: true })
      await tap(markOf(row('Cluck')))
      await expect.poll(selected).toEqual(['Cluck'])
    })

    it('drags no marks with a pointer', async () => {
      await showSelecting('pointer')
      await dragThrough(markOf(row('Angeline')), [between('Angeline', 'Forked')], {
        liftUnderFinger: true,
      })
      await row('Soldier').click()
      await expect.poll(selected).toEqual(['Soldier'])
    })

    it('returns focus to More when the mode ends under the finger', async () => {
      await showSelecting()
      const finger = holdTouch(markOf(row('Angeline')))
      finger.moveTo(center(markOf(row('Forked')).element()))
      await expect.poll(selected).toEqual(['Angeline', 'Cluck', 'Forked'])
      await userEvent.keyboard('{Escape}')
      await expect.element(page.getByRole('button', { name: MORE_ACTIONS })).toHaveFocus()
      finger.lift()
    })
  })

  describe('in a long list', () => {
    const IDS = Array.from({ length: 60 }, (_, index) => `t${index}`)

    function LongList({
      frames,
      onSelection,
      onRemove,
    }: {
      frames: FrameSource
      onSelection: (selection: SelectionMode) => void
      onRemove: (remove: (id: string) => void) => void
    }) {
      const [ids, setIds] = useState(IDS)
      const selection = useSelectionMode(ids)
      useLayoutEffect(() => {
        onSelection(selection)
        onRemove((id) => setIds((current) => current.filter((other) => other !== id)))
      })
      return (
        <RowList
          label="Long"
          virtualized
          frames={frames}
          selectionMode={selection.active ? 'multiple' : 'none'}
          selectionBehavior="toggle"
          selectedKeys={selection.selected}
          onRowGesture={selection.gesture}
        >
          {ids.map((id) => (
            <Row key={id} id={id} textValue={id} title={id} />
          ))}
        </RowList>
      )
    }

    const rowOf = (id: string) => page.getByRole('row', { name: id, exact: true })
    const mark = (id: string) => markOf(rowOf(id))
    const scroller = () => page.getByTestId('scroller').element()
    const atEnd = () =>
      scroller().scrollTop + scroller().clientHeight >= scroller().scrollHeight - 1

    /** The list while selecting, with `over` drawn over it. */
    async function showLong(over?: ReactNode) {
      const { frames, runUntil } = manualFrames()
      let selection!: SelectionMode
      let remove!: (id: string) => void
      renderWithProviders(
        <>
          <div data-testid="scroller" className="h-96 overflow-y-auto">
            <LongList
              frames={frames}
              onSelection={(next) => (selection = next)}
              onRemove={(next) => (remove = next)}
            />
          </div>
          {over}
        </>,
        { density: 'touch' },
      )
      await expect.element(rowOf('t1')).toBeVisible()
      act(() => selection.enter())
      await expect.poll(() => mark('t1').query()).not.toBeNull()
      return {
        runUntil,
        exit: () => act(() => selection.exit()),
        remove: (id: string) => act(() => remove(id)),
        selected: () => IDS.filter((id) => selection.selected.has(id)),
      }
    }
    /** At the mark of `t1`, `fromBottom` px above the scroller's bottom edge. */
    const nearBottom = (fromBottom: number) => ({
      x: center(mark('t1').element()).x,
      y: scroller().getBoundingClientRect().bottom - fromBottom,
    })
    /** The id of the row drawn at `at`. */
    const idAt = (at: { x: number; y: number }) =>
      document.elementFromPoint(at.x, at.y)?.closest<HTMLElement>('[role="row"]')?.dataset.key ?? ''
    const through = (id: string) => IDS.slice(1, IDS.indexOf(id) + 1)

    it('keeps scrolling and selecting at the edge', async () => {
      const { runUntil, selected } = await showLong()
      const finger = holdTouch(mark('t1'))
      const edge = nearBottom(8)
      finger.moveTo(edge)
      runUntil(() => scroller().scrollTop > 1000)
      expect(scroller().scrollTop).toBeGreaterThan(1000)
      // The row the drag began on is no longer drawn, and the drag goes on without it.
      await expect.element(rowOf('t1')).not.toBeInTheDocument()
      await expect.poll(selected).toEqual(through(idAt(edge)))

      const reached = scroller().scrollTop
      runUntil(atEnd)
      expect(scroller().scrollTop).toBeGreaterThan(reached)
      await expect.poll(selected).toEqual(IDS.slice(1))

      const above = { ...edge, y: edge.y - 150 }
      finger.moveTo(above)
      await expect.poll(selected).toEqual(through(idAt(above)))
      expect(selected().length).toBeLessThan(IDS.length - 1)
      finger.lift()
    })

    it.each([
      ['is cancelled', ({ finger }) => finger.cancel()],
      ['loses its pointer', () => fire(scroller(), 'lostpointercapture')],
      ['loses its first row', ({ list }) => list.remove('t1')],
    ] as [
      string,
      (drag: {
        finger: ReturnType<typeof holdTouch>
        list: Awaited<ReturnType<typeof showLong>>
      }) => void,
    ][])('keeps the rows reached when the drag %s', async (_, cutOff) => {
      const list = await showLong()
      const finger = holdTouch(mark('t1'))
      const edge = nearBottom(8)
      finger.moveTo(edge)
      list.runUntil(() => scroller().scrollTop > 1000)
      // The first row is no longer drawn, which alone must not end the drag.
      await expect.element(rowOf('t1')).not.toBeInTheDocument()
      await expect.poll(list.selected).toEqual(through(idAt(edge)))
      cutOff({ finger, list })
      const kept = list.selected()
      expect(kept.length).toBeGreaterThan(4)
      const stoppedAt = scroller().scrollTop
      list.runUntil(atEnd, 20)
      expect(scroller().scrollTop).toBe(stoppedAt)
      finger.lift()
      expect(list.selected()).toEqual(kept)

      const tapped = idAt({ ...edge, y: edge.y - 150 })
      expect(kept).toContain(tapped)
      await tap(mark(tapped))
      await expect.poll(list.selected).toEqual(kept.filter((id) => id !== tapped))
    })

    it('stops scrolling when the mode ends', async () => {
      const list = await showLong()
      const finger = holdTouch(mark('t1'))
      finger.moveTo(nearBottom(8))
      await expect.poll(() => list.selected().length).toBeGreaterThan(1)
      list.exit()
      list.runUntil(() => scroller().scrollTop > 0)
      expect(scroller().scrollTop).toBe(0)
      finger.lift()
    })

    it('reaches no row under a bar, and none in a list over this one', async () => {
      const gesture = vi.fn()
      const list = await showLong(
        <>
          <div data-testid="bar" className="bg-page fixed inset-x-0 top-72 h-96" />
          <div data-testid="sheet" className="bg-page fixed inset-x-0 top-28 h-12 overflow-y-auto">
            <RowList label="Other" selectionMode="multiple" onRowGesture={gesture}>
              <Row id="other" textValue="other" title="other" />
            </RowList>
          </div>
        </>,
      )
      const finger = holdTouch(mark('t1'))
      const { x } = center(mark('t1').element())
      finger.moveTo({ x, y: center(mark('t2').element()).y - 8 })
      await expect.poll(() => list.selected()).toContain('t1')
      const before = list.selected()
      finger.moveTo({ x, y: center(rowOf('other').element()).y })
      await act(async () => {})
      expect(list.selected()).toEqual(before)

      const barTop = page.getByTestId('bar').element().getBoundingClientRect().top
      finger.moveTo({ x, y: barTop + 60 })
      await expect.poll(list.selected).toEqual(through(idAt({ x, y: barTop - 5 })))
      finger.lift()
      expect(gesture).not.toHaveBeenCalled()
    })

    /** Runs `lift`, then the timer React Aria presses a row on when no click follows a lift. */
    const runPress = (lift: () => void) => {
      vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
      try {
        lift()
        act(() => void vi.advanceTimersByTime(1000))
      } finally {
        vi.useRealTimers()
      }
    }

    it('leaves the first row as the drag left it when the finger lifts there', async () => {
      const list = await showLong()
      const finger = holdTouch(mark('t1'))
      const from = center(mark('t1').element())
      finger.moveTo(center(mark('t3').element()))
      await expect.poll(list.selected).toEqual(['t1', 't2', 't3'])
      finger.moveTo(from)
      await expect.poll(list.selected).toEqual(['t1'])
      runPress(finger.lift)
      expect(list.selected()).toEqual(['t1'])
    })

    it('ignores a second finger', async () => {
      const list = await showLong()
      const finger = holdTouch(mark('t1'))
      finger.moveTo(center(mark('t3').element()))
      await expect.poll(list.selected).toEqual(['t1', 't2', 't3'])
      const second = rowOf('t5').element().querySelector('[data-row-title]')!
      const other = { pointerId: 8, isPrimary: false }
      fire(second, 'pointerdown', center(second), 'touch', other)
      runPress(() => fire(second, 'pointerup', center(second), 'touch', other))
      expect(list.selected()).toEqual(['t1', 't2', 't3'])
      finger.moveTo(center(mark('t4').element()))
      await expect.poll(list.selected).toEqual(['t1', 't2', 't3', 't4'])
      finger.lift()
    })

    it('swallows the click a drag ends in, and no later one', async () => {
      await showLong()
      const clicked = vi.fn()
      const target = rowOf('t2').element()
      target.addEventListener('click', clicked)
      const click = () =>
        target.dispatchEvent(
          new MouseEvent('click', { bubbles: true, cancelable: true, detail: 1 }),
        )
      for (const ends of ['in a click', 'in none']) {
        clicked.mockClear()
        const finger = holdTouch(mark('t1'))
        finger.moveTo(center(mark('t2').element()))
        finger.lift()
        if (ends === 'in a click') click()
        expect(clicked).not.toHaveBeenCalled()
        fire(target, 'pointerdown', center(target), 'touch')
        click()
        expect(clicked).toHaveBeenCalledOnce()
        fire(target, 'pointercancel', center(target), 'touch')
      }
    })
  })
})
