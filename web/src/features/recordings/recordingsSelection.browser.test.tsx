import { beforeEach, describe, expect, it } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { createTune } from '../../commands/tunes'
import type { CrosstuneDb } from '../../db/schema'
import { destination } from '../../layout/destinations'
import { openTestDb } from '../../test/db'
import { center, holdTouch } from '../../test/gestures'
import { onPlatform } from '../../test/platform'
import { fakePlayer } from '../../test/providers'
import { renderApp } from '../../test/renderApp'
import { entitlementRow, oldestRecordings, recordingRow } from '../../test/rows'
import { DELETE } from '../../ui/confirmCopy'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { UNDO } from '../../ui/Toast'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { SEARCH_TUNES } from '../catalog/catalogCopy'
import type { Player } from '../player/usePlayer'
import { openTuneName } from './recordingNames'
import { DELETE_WHILE_SPLITTING } from '../practice/splitCopy'
import { SELECT, SELECT_ALL, selectedTitle } from '../selection/selectionCopy'
import {
  linkToTuneName,
  deleteRecordingsTitle,
  heldRecordingsLine,
  LINK_TO_TUNE,
  linkedRecordingsToast,
  SELECT_RECORDINGS,
} from './recordingsCopy'

const PHONE = { width: 390, height: 844 }
const WIDE = { width: 1280, height: 800 }
const RECORDINGS = destination('recordings')

let db: CrosstuneDb
let analytics: ReturnType<typeof recordingAnalytics>

beforeEach(() => {
  db = openTestDb()
  analytics = recordingAnalytics()
  window.dispatchEvent(new StorageEvent('storage', { key: null }))
})

async function show(player?: Player) {
  return renderApp({
    player,
    path: RECORDINGS.root,
    db,
    frame: WIDE,
    wrap: (app) => <AnalyticsProvider client={analytics}>{app}</AnalyticsProvider>,
  })
}

const row = (name: string) => page.getByRole('row', { name: new RegExp(`^${name}`) })
const title = (n: number) => page.getByText(selectedTitle(n), { exact: true })
const sent = (name: string) => analytics.sends().filter((send) => send.name === name)
const tuneOf = async (id: string) => (await db.recordings.get(id))?.tune_id
const deletedAt = async (id: string) => (await db.recordings.get(id))?.deleted_at

async function startSelecting() {
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: SELECT_RECORDINGS }).click()
}

it('links an unfiled and a filed recording to one tune with Undo', async () => {
  const a = await createTune(
    db,
    { composer_names: [], title: 'Cluck Old Hen' },
    { learned_from_names: [], status: 'known' },
  )
  const b = await createTune(
    db,
    { composer_names: [], title: 'Forked Deer' },
    { learned_from_names: [], status: 'known' },
  )
  await db.recordings.bulkPut([
    recordingRow('loose', { label: 'Loose recording' }),
    recordingRow('filed', { label: 'Filed recording', tune_id: a.tuneId }),
  ])
  await show()
  await expect.element(row('Loose recording')).toBeVisible()
  await startSelecting()
  await row('Loose recording').click()
  await row('Filed recording').click()
  await expect.element(title(2)).toBeVisible()

  await page.getByRole('button', { name: LINK_TO_TUNE, exact: true }).click()
  const picker = page.getByRole('dialog', { name: LINK_TO_TUNE })
  await picker.getByRole('searchbox', { name: SEARCH_TUNES }).fill('forked')
  await picker.getByRole('row', { name: linkToTuneName('Forked Deer'), exact: true }).click()
  await expect.poll(() => tuneOf('loose')).toBe(b.tuneId)
  await expect.poll(() => tuneOf('filed')).toBe(b.tuneId)
  await expect.element(page.getByText(linkedRecordingsToast(2, 'Forked Deer'))).toBeVisible()
  await expect.element(title(2)).not.toBeInTheDocument()
  await expect
    .poll(() => sent('recording_filed').map((send) => send.props))
    .toEqual([
      { from: 'unfiled', origin: 'recorded', recording_id: 'loose', tune_id: b.tuneId },
      { from: 'other_tune', origin: 'recorded', recording_id: 'filed', tune_id: b.tuneId },
    ])

  await page.getByRole('button', { name: UNDO }).click()
  await expect.poll(() => tuneOf('loose')).toBeNull()
  await expect.poll(() => tuneOf('filed')).toBe(a.tuneId)
})

it('links a recording a free plan does not play', async () => {
  const { tuneId } = await createTune(
    db,
    { composer_names: [], title: 'Cluck Old Hen' },
    { learned_from_names: [], status: 'known' },
  )
  await db.entitlements.put(entitlementRow())
  await db.recordings.bulkPut([...oldestRecordings(), recordingRow('sixth', { label: 'Sixth' })])
  await show()
  await expect.element(row('Sixth')).toBeVisible()
  await startSelecting()
  await row('Sixth').click()
  await page.getByRole('button', { name: LINK_TO_TUNE, exact: true }).click()
  await page
    .getByRole('dialog', { name: LINK_TO_TUNE })
    .getByRole('row', { name: linkToTuneName('Cluck Old Hen'), exact: true })
    .click()
  await expect.poll(() => tuneOf('sixth')).toBe(tuneId)
})

it('asks before a delete, names the split parent that stays, and keeps it', async () => {
  await db.recordings.bulkPut([
    recordingRow('plain', { label: 'Plain recording' }),
    recordingRow('parent', { label: 'Parent recording' }),
    recordingRow('piece', {
      label: 'Piece recording',
      split_from_id: 'parent',
      state: 'processing',
    }),
  ])
  await show()
  await expect.element(row('Plain recording')).toBeVisible()
  await startSelecting()
  await row('Plain recording').click()
  await row('Parent recording').click()
  await page.getByRole('button', { name: DELETE, exact: true }).click()

  const question = page.getByRole('alertdialog', { name: deleteRecordingsTitle(2) })
  await expect.element(question).toHaveTextContent(heldRecordingsLine(1))
  await question.getByRole('button', { name: DELETE, exact: true }).click()
  await expect.poll(() => deletedAt('plain')).not.toBeNull()
  await expect.element(row('Plain recording')).not.toBeInTheDocument()
  await expect.element(title(2)).not.toBeInTheDocument()
  expect(await deletedAt('parent')).toBeNull()
  await expect.element(row('Parent recording')).toBeVisible()
  expect(sent('recording_deleted').map((send) => send.props)).toEqual([
    { origin: 'recorded', recording_id: 'plain' },
  ])
})

it('deletes a split parent with its waiting piece and names nothing as staying', async () => {
  await db.recordings.bulkPut([
    recordingRow('parent', { label: 'Parent recording' }),
    recordingRow('piece', {
      label: 'Piece recording',
      split_from_id: 'parent',
      state: 'processing',
    }),
  ])
  await show()
  await expect.element(row('Parent recording')).toBeVisible()
  await startSelecting()
  await row('Parent recording').click()
  await row('Piece recording').click()
  await page.getByRole('button', { name: DELETE, exact: true }).click()

  const question = page.getByRole('alertdialog', { name: deleteRecordingsTitle(2) })
  await expect.element(question).toBeVisible()
  await expect.element(question).not.toHaveTextContent(heldRecordingsLine(1))
  await question.getByRole('button', { name: DELETE, exact: true }).click()
  await expect.poll(() => deletedAt('parent')).not.toBeNull()
  await expect.poll(() => deletedAt('piece')).not.toBeNull()
})

it('keeps Delete in the bar, disabled with the reason, while every row is held', async () => {
  await db.recordings.bulkPut([
    recordingRow('parent', { label: 'Parent recording' }),
    recordingRow('piece', {
      label: 'Piece recording',
      split_from_id: 'parent',
      state: 'processing',
    }),
  ])
  await show()
  await expect.element(row('Parent recording')).toBeVisible()
  await startSelecting()
  await row('Parent recording').click()
  const remove = page.getByRole('button', { name: DELETE, exact: true })
  await expect.element(remove).toHaveAttribute('aria-disabled', 'true')
  await expect.element(remove).toHaveAccessibleDescription(DELETE_WHILE_SPLITTING)
  await remove.click({ force: true })
  await expect.element(page.getByRole('alertdialog')).not.toBeInTheDocument()
})

it("opens selection from a row's menu, and Escape leaves it", async () => {
  await db.recordings.bulkPut([
    recordingRow('one', { label: 'First recording' }),
    recordingRow('two', { label: 'Second recording' }),
  ])
  await show()
  await row('First recording').click({ button: 'right' })
  await page.getByRole('menuitem', { name: SELECT, exact: true }).click()
  await expect.element(title(1)).toBeVisible()
  await expect.element(row('First recording')).toHaveAttribute('aria-selected', 'true')
  await userEvent.keyboard('{Escape}')
  await expect.element(title(1)).not.toBeInTheDocument()
  await expect.element(page.getByRole('button', { name: MORE_ACTIONS })).toBeVisible()
})

it('returns focus to the section the mode was opened from', async () => {
  const { tuneId } = await createTune(
    db,
    { composer_names: [], title: 'Cluck Old Hen' },
    { learned_from_names: [], status: 'known' },
  )
  await db.recordings.bulkPut([
    recordingRow('loose', { label: 'Loose recording' }),
    recordingRow('filed', { label: 'Filed recording', tune_id: tuneId }),
  ])
  await show()
  await row('Filed recording').click({ button: 'right' })
  await page.getByRole('menuitem', { name: SELECT, exact: true }).click()
  await expect.element(title(1)).toBeVisible()
  // Focus in the bar, which leaves with the mode, so the screen has to put it back.
  await page.getByRole('button', { name: SELECT_ALL, exact: true }).click()
  await expect.element(title(2)).toBeVisible()
  await userEvent.keyboard('{Escape}')
  await expect.element(title(2)).not.toBeInTheDocument()
  const filedGrid = row('Filed recording').element().closest('[role="grid"]')!
  await expect.poll(() => filedGrid.contains(document.activeElement)).toBe(true)
})

it('toggles a row from its tune line while selecting, and stays on the list', async () => {
  const { tuneId } = await createTune(
    db,
    { composer_names: [], title: 'Cluck Old Hen' },
    { learned_from_names: [], status: 'known' },
  )
  await db.recordings.put(recordingRow('filed', { label: 'Filed recording', tune_id: tuneId }))
  // Off the tune sort the filed rows are one list, and each row names its tune.
  await show()
  await expect.element(row('Filed recording')).toBeVisible()
  await startSelecting()
  await expect
    .element(page.getByRole('button', { name: openTuneName('Cluck Old Hen') }))
    .not.toBeInTheDocument()
  await row('Filed recording').getByText('Cluck Old Hen', { exact: true }).click()
  await expect.element(row('Filed recording')).toHaveAttribute('aria-selected', 'true')
  await expect.element(title(1)).toBeVisible()
  await expect
    .element(page.getByRole('heading', { level: 1, name: 'Cluck Old Hen' }))
    .not.toBeInTheDocument()
})

it('selects across two sections with Cmd-click then Shift-click, and opens nothing', async () => {
  onPlatform('MacIntel')
  const { tuneId } = await createTune(
    db,
    { composer_names: [], title: 'Cluck Old Hen' },
    { learned_from_names: [], status: 'known' },
  )
  await db.recordings.bulkPut([
    ...['One', 'Two', 'Three'].map((label) => recordingRow(label, { label })),
    ...['Four', 'Five'].map((label) => recordingRow(label, { label, tune_id: tuneId })),
  ])
  const player = fakePlayer()
  const { router } = await show(player)
  await expect.element(page.getByRole('grid')).toHaveLength(2)
  const rows = () => page.getByRole('row').elements()
  await expect.element(page.getByRole('row')).toHaveLength(5)
  const title = (index: number) =>
    page.elementLocator(rows()[index]!.querySelector('[data-row-title]')!)
  const selected = () => rows().map((element) => element.getAttribute('aria-selected') === 'true')

  await title(1).click({ modifiers: ['Meta'] })
  await expect.poll(selected).toEqual([false, true, false, false, false])
  await title(3).click({ modifiers: ['Shift'] })
  await expect.poll(selected).toEqual([false, true, true, true, false])
  expect(player.play).not.toHaveBeenCalled()
  expect(router.state.location.pathname).toBe(RECORDINGS.root)

  // A list's last row has no next row, though another section follows it.
  ;(rows()[2] as HTMLElement).focus()
  await userEvent.keyboard('{Shift>}{ArrowDown}{/Shift}')
  await expect.poll(selected).toEqual([false, true, true, true, false])
  await expect.poll(() => document.activeElement === rows()[2]).toBe(true)
})

it('drags along the marks from one section into the next', async () => {
  const { tuneId } = await createTune(
    db,
    { composer_names: [], title: 'Cluck Old Hen' },
    { learned_from_names: [], status: 'known' },
  )
  await db.recordings.bulkPut([
    ...['One', 'Two'].map((label) => recordingRow(label, { label })),
    ...['Three', 'Four'].map((label) => recordingRow(label, { label, tune_id: tuneId })),
  ])
  await renderApp({ path: RECORDINGS.root, db, frame: PHONE, density: 'touch' })
  const rows = () => page.getByRole('row').elements()
  await expect.element(page.getByRole('row')).toHaveLength(4)
  await startSelecting()
  const mark = (index: number) => rows()[index]!.querySelector('[data-selection-mark]')!
  await expect
    .element(page.getByRole('row').nth(3).getByCss('[data-selection-mark]'))
    .toBeInTheDocument()
  const selected = () => rows().map((element) => element.getAttribute('aria-selected') === 'true')
  const finger = holdTouch(page.elementLocator(mark(1)))
  const from = center(mark(1))
  // Over the heading between the sections the last row reached stays the last.
  const gap = rows()[1]!.getBoundingClientRect().bottom
  finger.moveTo({ ...from, y: (gap + rows()[2]!.getBoundingClientRect().top) / 2 })
  await expect.poll(selected).toEqual([false, true, false, false])
  finger.moveTo(center(mark(2)))
  await expect.poll(selected).toEqual([false, true, true, false])
  finger.lift()
})

it('offers the bar actions on a selected recording', async () => {
  await db.recordings.bulkPut([
    recordingRow('plain', { label: 'Plain recording' }),
    recordingRow('parent', { label: 'Parent recording' }),
    recordingRow('piece', {
      label: 'Piece recording',
      split_from_id: 'parent',
      state: 'processing',
    }),
  ])
  await show()
  await expect.element(row('Parent recording')).toBeVisible()
  await startSelecting()
  const remove = page.getByRole('menuitem', { name: DELETE })

  // Held by a split, and the only one selected.
  await row('Parent recording').click()
  await row('Parent recording').click({ button: 'right' })
  await expect.element(page.getByRole('menuitem', { name: LINK_TO_TUNE })).toBeVisible()
  await expect.element(remove).toHaveAttribute('aria-disabled', 'true')
  await expect.element(remove).toHaveAccessibleDescription(DELETE_WHILE_SPLITTING)
  await userEvent.keyboard('{Escape}')
  await expect.element(page.getByRole('menu')).not.toBeInTheDocument()

  await row('Parent recording').click()
  await row('Plain recording').click()
  await row('Plain recording').click({ button: 'right' })
  await remove.click()
  const question = page.getByRole('alertdialog', { name: deleteRecordingsTitle(1) })
  await expect.element(question).toBeVisible()
  expect(await deletedAt('plain')).toBeNull()
  await question.getByRole('button', { name: DELETE, exact: true }).click()
  await expect.poll(() => deletedAt('plain')).not.toBeNull()
  await expect.element(title(1)).not.toBeInTheDocument()
  await expect.element(row('Plain recording')).not.toBeInTheDocument()
  // The recording is gone, so the focus goes to one that stayed.
  await expect
    .poll(() => page.getByRole('grid').element().contains(document.activeElement))
    .toBe(true)
})

describe('when the section acted on goes away', () => {
  /** One unfiled recording, and one filed under a tune, so each is a section of its own. */
  async function showTwoSections() {
    onPlatform('MacIntel')
    const { tuneId } = await createTune(
      db,
      { composer_names: [], title: 'Cluck Old Hen' },
      { learned_from_names: [], status: 'known' },
    )
    await db.recordings.bulkPut([
      recordingRow('loose', { label: 'Loose recording' }),
      recordingRow('filed', { label: 'Filed recording', tune_id: tuneId }),
    ])
    await show()
    await expect.element(row('Filed recording')).toBeVisible()
  }
  const focusInFiled = () =>
    row('Filed recording').element().closest('[role="grid"]')!.contains(document.activeElement)

  it.each(['a click', 'More'])(
    'moves focus to a section that stayed, when %s started selecting',
    async (start) => {
      await showTwoSections()
      if (start === 'More') await startSelecting()
      const modifiers = start === 'More' ? [] : (['Meta'] as const)
      await row('Loose recording').click({ modifiers: [...modifiers] })
      await row('Filed recording').click({ modifiers: [...modifiers] })
      await row('Loose recording').click({ button: 'right' })
      await expect.element(page.getByRole('menu', { name: selectedTitle(2) })).toBeVisible()

      await db.recordings.update('loose', { deleted_at: new Date().toISOString() })
      await expect.element(row('Loose recording')).not.toBeInTheDocument()
      await expect.element(page.getByRole('menu')).not.toBeInTheDocument()
      await expect.poll(focusInFiled).toBe(true)
      await expect.element(title(1)).toBeVisible()
    },
  )

  it.each(['menu', 'bar'])('moves focus there after Delete in the %s empties it', async (from) => {
    await showTwoSections()
    await row('Loose recording').click({ modifiers: ['Meta'] })
    if (from === 'menu') {
      await row('Loose recording').click({ button: 'right' })
      await page.getByRole('menuitem', { name: DELETE }).click()
    } else {
      await page.getByRole('button', { name: DELETE, exact: true }).click()
    }
    const question = page.getByRole('alertdialog')
    await question.getByRole('button', { name: DELETE, exact: true }).click()
    await expect.element(row('Loose recording')).not.toBeInTheDocument()
    await expect.element(question).not.toBeInTheDocument()
    await expect.poll(focusInFiled).toBe(true)
  })
})
