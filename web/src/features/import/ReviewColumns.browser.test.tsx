import { page } from 'vitest/browser'
import { beforeEach, expect, it } from 'vitest'
import { STATUS_LABELS } from '../../constants'
import { importSheet, mountImport, storedTitles } from '../../test/importSheet'
import { BACK, CONTINUE } from '../../ui/confirmCopy'
import { NOT_SET } from '../../ui/fieldCopy'
import { KEY } from '../../ui/keyName'
import { recordingAnalytics } from '../../usage/testing'
import { PART_MODE_LABELS } from '../tune/detailFields'
import { TITLE_FIELD } from '../tune/tuneFormCopy'
import {
  addTunesLabel,
  COLUMN_GOES_TO,
  COLUMN_TARGET_LABELS,
  columnButtonName,
  COLUMNS,
  FILE,
  FIRST_ROW_IS_COLUMN_NAMES,
  leftToChooseText,
  moreDetailsName,
  REVIEW,
  fullTuningLabel,
} from './importCopy'
import { targetLabel, tuningTarget, type ColumnTarget } from './table/targets'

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
  await change('Tuning', 'choose_instrument', fullTuningLabel('violin'))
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

it('a tune shows its own details after the columns change', async () => {
  mountImport()
  await dropCsv('Tune,Mode', 'Lost Girl,Dorian')
  const mode = (value: string) => button(`${value} ${PART_MODE_LABELS[0]}`)
  await button(moreDetailsName('Lost Girl')).click()
  await expect.element(mode('dorian')).toBeVisible()
  await dialog().getByRole('switch', { name: FIRST_ROW_IS_COLUMN_NAMES }).click({ force: true })
  await button(moreDetailsName('Tune')).click()
  await expect.element(mode(NOT_SET)).toBeVisible()
})

it('sets the key and the status of a tune whose table has no column for them', async () => {
  const { db } = mountImport()
  await dropCsv('Tune', 'Lost Girl')
  await button(moreDetailsName('Lost Girl')).click()
  await dialog().getByRole('radio', { name: STATUS_LABELS.learning }).click()
  await button(`${NOT_SET} ${KEY}`).click()
  await page.getByRole('option', { name: 'D', exact: true }).click()
  await button(addTunesLabel(1)).click()
  await expect.poll(() => db.tunes.toArray()).toMatchObject([{ title: 'Lost Girl', key: 'D' }])
  expect(await db.user_tunes.toArray()).toMatchObject([{ status: 'learning' }])
})

it('reports the review once, when no column waits', async () => {
  const analytics = recordingAnalytics()
  mountImport({ analytics })
  await dropCsv('Key,Status', 'D,Known', 'A,Learning')
  await expect.element(dialog().getByText(leftToChooseText(1))).toBeVisible()
  await change('Key', 'key', TITLE_FIELD)
  await change('Status', 'status', COLUMN_TARGET_LABELS.notes)
  await expect.element(button(addTunesLabel(2))).toBeEnabled()
  const reviewed = analytics.sends().filter(({ name }) => name === 'import_reviewed')
  expect(reviewed).toMatchObject([{ props: { count_bucket: '1-9' } }])
})

it("shows the table's rows while no column holds the titles, with tunes beside the table", async () => {
  const { db } = mountImport()
  await importSheet.paste(
    ['Sally Ann', '', '| Tune | Genre |', '| --- | --- |', '| Lost Girl | Irish |'].join('\n'),
  )
  await change('Tune', 'title', COLUMN_TARGET_LABELS.dont_import)
  await expect.element(dialog().getByText(/Lost Girl/)).toBeVisible()
  await change('Tune', 'dont_import', TITLE_FIELD)
  await button(addTunesLabel(2)).click()
  await expect.poll(() => storedTitles(db)).toEqual(['Lost Girl', 'Sally Ann'])
})

it('changes the columns page that a smaller window shows during the question', async () => {
  const { db } = mountImport()
  await dropCsv('Tune,Tuning', 'Lost Girl,AEAE')
  await titleField().fill('Edited')
  await change('Tuning', 'choose_instrument', fullTuningLabel('violin'))
  await page.viewport(390, 844)
  await expect.element(page.getByRole('dialog', { name: COLUMNS }).first()).toBeInTheDocument()
  await importSheet.discardReview()
  await expect.element(pageNamed(COLUMNS)).toBeVisible()
  await expect.element(column('Tuning', tuningTarget('violin'))).toBeVisible()
  await button(CONTINUE).click()
  await button(addTunesLabel(1)).click()
  await expect.poll(() => storedTitles(db)).toEqual(['Lost Girl'])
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
