import { page } from 'vitest/browser'
import { beforeEach, expect, it } from 'vitest'
import { importSheet, mountImport, storedTitles } from '../../test/importSheet'
import { BACK, CONTINUE } from '../../ui/confirmCopy'
import { TITLE_FIELD } from '../tune/tuneFormCopy'
import {
  addTunesLabel,
  CHOOSE_TITLE_COLUMN,
  COLUMN_GOES_TO,
  COLUMN_TARGET_LABELS,
  columnButtonName,
  editTuneName,
  FIRST_ROW_IS_COLUMN_NAMES,
  leftToChooseText,
  repeatedColumnName,
  tuningLabel,
  unnamedColumn,
} from './importCopy'
import type { ColumnTarget } from './table/targets'
import { targetLabel } from './table/targets'

const { button, dialog, drop, retitle } = importSheet

beforeEach(() => page.viewport(390, 844))

const dropCsv = (...lines: string[]) => drop(new File([lines.join('\n')], 'tunes.csv'))
const column = (name: string, target: ColumnTarget) =>
  button(columnButtonName(name, targetLabel(target)))

async function change(name: string, from: ColumnTarget, to: string) {
  await column(name, from).click()
  await page
    .getByRole('menu', { name: COLUMN_GOES_TO })
    .getByRole('menuitemradio', { name: to, exact: true })
    .click()
}

const toggleColumnNames = () =>
  dialog().getByRole('switch', { name: FIRST_ROW_IS_COLUMN_NAMES }).click({ force: true })

it("Continue waits for the tuning column's instrument", async () => {
  const { db } = mountImport()
  await dropCsv('Tune,Tuning', 'Lost Girl,AEAE', 'Sally Ann,GDGD')
  await expect.element(column('Tuning', 'choose_instrument')).toBeVisible()
  await expect.element(dialog().getByText(leftToChooseText(1))).toBeVisible()
  await expect.element(button(CONTINUE)).toBeDisabled()
  await change('Tuning', 'choose_instrument', tuningLabel('violin'))
  await expect.element(dialog().getByText(leftToChooseText(1))).not.toBeInTheDocument()
  await button(CONTINUE).click()
  await button(addTunesLabel(2)).click()
  await expect
    .poll(async () => (await db.tunes.toArray()).map(({ tunings }) => Object.keys(tunings)))
    .toEqual([['violin'], ['violin']])
})

it('Continue waits for a column of titles', async () => {
  mountImport()
  await dropCsv('Tune,Key', 'Lost Girl,A')
  await change('Tune', 'title', COLUMN_TARGET_LABELS.dont_import)
  await expect.element(dialog().getByText(CHOOSE_TITLE_COLUMN)).toBeVisible()
  await expect.element(button(CONTINUE)).toBeDisabled()
  await change('Tune', 'dont_import', TITLE_FIELD)
  await expect.element(button(CONTINUE)).toBeEnabled()
})

it('the switch for the names changes no target', async () => {
  const { db } = mountImport()
  await dropCsv('Tune,Extra', 'Lost Girl,x')
  await change('Extra', 'dont_import', COLUMN_TARGET_LABELS.notes)
  await toggleColumnNames()
  await expect.element(column(unnamedColumn(2), 'notes')).toBeVisible()
  await button(CONTINUE).click()
  await button(addTunesLabel(2)).click()
  await expect.poll(() => storedTitles(db)).toEqual(['Lost Girl', 'Tune'])
})

it('asks before a changed column replaces an edited review', async () => {
  mountImport()
  await dropCsv('Tune,Other', 'Lost Girl,Sally Ann')
  await button(CONTINUE).click()
  await retitle('Lost Girl', 'Edited')
  await button(BACK).click()
  await button(CONTINUE).click()
  await expect.element(button(editTuneName('Edited'))).toBeVisible()
  await button(BACK).click()
  await change('Other', 'dont_import', TITLE_FIELD)
  await button(CONTINUE).click()
  await importSheet.discardReview()
  await expect.element(button(editTuneName('Sally Ann'))).toBeVisible()
})

it('keeps an edited review while the columns end as they were', async () => {
  mountImport()
  await dropCsv('Tune,Other', 'Lost Girl,Sally Ann')
  await button(CONTINUE).click()
  await retitle('Lost Girl', 'Edited')
  await button(BACK).click()
  await change('Tune', 'title', TITLE_FIELD)
  await toggleColumnNames()
  await expect.element(column(unnamedColumn(1), 'title')).toBeVisible()
  await toggleColumnNames()
  await button(CONTINUE).click()
  await expect.element(button(editTuneName('Edited'))).toBeVisible()
})

it('offers Tunings again after another choice, also with no column names', async () => {
  mountImport()
  await dropCsv('Tune,Tunings', 'Lost Girl,Violin: AEAE')
  await toggleColumnNames()
  await change(unnamedColumn(2), 'tunings', COLUMN_TARGET_LABELS.notes)
  await change(unnamedColumn(2), 'notes', COLUMN_TARGET_LABELS.tunings)
  await expect.element(column(unnamedColumn(2), 'tunings')).toBeVisible()
})

it('columns with one name have buttons with different names', async () => {
  mountImport()
  await dropCsv('Tune,Extra,Extra', 'Lost Girl,x,y')
  await expect.element(column(repeatedColumnName('Extra', 2), 'dont_import')).toBeVisible()
  await expect.element(column(repeatedColumnName('Extra', 3), 'dont_import')).toBeVisible()
})

it('keeps its place when a column changes', async () => {
  mountImport()
  const names = Array.from({ length: 40 }, (_, index) => `Extra ${index}`)
  await dropCsv(['Tune', ...names].join(','), ['Lost Girl', ...names.map(() => 'x')].join(','))
  const last = names.at(-1)!
  await expect.element(column(last, 'dont_import')).toBeInTheDocument()
  await change(last, 'dont_import', COLUMN_TARGET_LABELS.notes)
  await expect.element(column(last, 'notes')).toBeInViewport()
})
