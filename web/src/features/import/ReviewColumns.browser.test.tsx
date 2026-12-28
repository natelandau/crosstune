import { page } from 'vitest/browser'
import { beforeEach, expect, it } from 'vitest'
import { importSheet, mountImport, storedTitles } from '../../test/importSheet'
import { BACK } from '../../ui/confirmCopy'
import { TITLE_FIELD } from '../tune/tuneFormCopy'
import {
  addTunesLabel,
  COLUMN_GOES_TO,
  COLUMN_TARGET_LABELS,
  columnButtonName,
  COLUMNS,
  FILE,
  leftToChooseText,
  moreDetailsName,
  REVIEW,
  tuningLabel,
} from './importCopy'
import { targetLabel, type ColumnTarget } from './table/targets'

const { button, dialog, drop, pageNamed } = importSheet

beforeEach(() => page.viewport(1280, 900))

const dropCsv = (...lines: string[]) => drop(new File([lines.join('\n')], 'tunes.csv'))
const column = (name: string, target: ColumnTarget) =>
  button(columnButtonName(name, targetLabel(target)))
const titleField = () => dialog().getByRole('textbox', { name: TITLE_FIELD, exact: true })

async function change(name: string, from: ColumnTarget, to: string) {
  await column(name, from).click()
  const menu = page.getByRole('menu', { name: COLUMN_GOES_TO })
  await menu.getByRole('menuitemradio', { name: to, exact: true }).click()
  // A menu that still closes would be there beside the next one.
  await expect.element(menu).not.toBeInTheDocument()
}

it('Add waits for the columns over the tunes', async () => {
  const { db } = mountImport()
  await dropCsv('Tune,Tuning', 'Lost Girl,AEAE', 'Sally Ann,GDGD')
  await expect.element(pageNamed(REVIEW)).toBeVisible()
  await expect.element(dialog().getByText(leftToChooseText(1))).toBeVisible()
  await expect.element(button(addTunesLabel(2))).toBeDisabled()
  await change('Tuning', 'choose_instrument', tuningLabel('violin'))
  await change('Tune', 'title', COLUMN_TARGET_LABELS.dont_import)
  await expect.element(dialog().getByText(leftToChooseText(1))).toBeVisible()
  // The values stay in view, to see which column holds the titles.
  await expect.element(dialog().getByText(/Lost Girl/)).toBeVisible()
  await change('Tune', 'dont_import', TITLE_FIELD)
  await button(addTunesLabel(2)).click()
  await expect.poll(() => storedTitles(db)).toEqual(['Lost Girl', 'Sally Ann'])
})

it('a changed column asks before it replaces an edited tune', async () => {
  mountImport()
  await dropCsv('Tune,Other', 'Lost Girl,Sally Ann')
  await titleField().fill('Edited')
  await change('Other', 'dont_import', TITLE_FIELD)
  await importSheet.discardReview()
  await expect.element(titleField()).toHaveValue('Sally Ann')
  // With no edits the change needs no question.
  await change('Tune', 'dont_import', TITLE_FIELD)
  await expect.element(titleField()).toHaveValue('Lost Girl')
})

it('Back leads to where the table came from', async () => {
  mountImport()
  await dropCsv('Tune', 'Lost Girl')
  await expect.element(pageNamed(REVIEW)).toBeVisible()
  await button(BACK).click()
  await expect.element(pageNamed(FILE)).toBeVisible()
})

it('a window that changes its size keeps the choices and the edits', async () => {
  mountImport()
  await dropCsv('Tune,Other', 'Lost Girl,Sally Ann')
  await change('Other', 'dont_import', COLUMN_TARGET_LABELS.notes)
  await titleField().fill('Edited')
  await page.viewport(390, 844)
  await expect.element(pageNamed(REVIEW)).toBeVisible()
  await button(BACK).click()
  await expect.element(column('Other', 'notes')).toBeVisible()
  await page.viewport(1280, 900)
  await expect.element(titleField()).toHaveValue('Edited')
  await expect.element(column('Other', 'notes')).toBeVisible()
})

it('a phone shows the columns page while a column still waits', async () => {
  mountImport()
  await dropCsv('Tune,Tuning', 'Lost Girl,AEAE')
  await expect.element(pageNamed(REVIEW)).toBeVisible()
  await page.viewport(390, 844)
  await expect.element(pageNamed(COLUMNS)).toBeVisible()
})

it("shows a change made in a tune's other fields under its column", async () => {
  mountImport()
  await dropCsv('Tune,Genre', 'Lost Girl,Irish')
  await expect.element(dialog().getByText(/Irish/)).toBeVisible()
  await button(moreDetailsName('Lost Girl')).click()
  await dialog().getByRole('combobox', { name: COLUMN_TARGET_LABELS.genre }).fill('Old time')
  await button(moreDetailsName('Lost Girl')).click()
  await expect.element(dialog().getByText(/Old time/)).toBeVisible()
})
