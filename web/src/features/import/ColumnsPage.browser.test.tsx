import { page, type Locator } from 'vitest/browser'
import { beforeEach, expect, it } from 'vitest'
import { importSheet, mountImport, storedTitles } from '../../test/importSheet'
import { workbookOf } from '../../test/workbookFile'
import { BACK, CANCEL, CONTINUE } from '../../ui/confirmCopy'
import type { ImportSource } from '../../usage/events'
import { recordingAnalytics } from '../../usage/testing'
import { formatLearnedOn } from '../tune/attributeRows'
import { TITLE_FIELD } from '../tune/tuneFormCopy'
import {
  addTunesLabel,
  CHOOSE_TITLE_COLUMN,
  COLUMN_GOES_TO,
  COLUMN_TARGET_LABELS,
  columnButtonName,
  DISCARD_IMPORT_TITLE,
  editTuneName,
  FIRST_ROW_IS_COLUMN_NAMES,
  IMPORT_ANOTHER_LIST,
  leftToChooseText,
  repeatedColumnName,
  fullTuningLabel,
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
  await change('Tuning', 'choose_instrument', fullTuningLabel('violin'))
  await expect.element(dialog().getByText(leftToChooseText(1))).not.toBeInTheDocument()
  await button(CONTINUE).click()
  await button(addTunesLabel(2)).click()
  await expect
    .poll(async () => (await db.tunes.toArray()).map(({ tunings }) => Object.keys(tunings)))
    .toEqual([['violin'], ['violin']])
})

it('reports one review, also after Back, a change of a column, and Continue', async () => {
  const analytics = recordingAnalytics()
  mountImport({ analytics })
  await dropCsv('Tune,Extra', 'Lost Girl,x')
  await button(CONTINUE).click()
  await expect.element(button(addTunesLabel(1))).toBeEnabled()
  await button(BACK).click()
  await change('Extra', 'dont_import', COLUMN_TARGET_LABELS.notes)
  await button(CONTINUE).click()
  await expect.element(button(addTunesLabel(1))).toBeEnabled()
  const reviewed = analytics.sends().filter(({ name }) => name === 'import_reviewed')
  expect(reviewed).toMatchObject([{ props: { import_source: 'file', reader: 'table' } }])
})

const TABLE = 'Tune\tOther\nLost Girl\tx'
const pasteTable = async (text: string) => {
  await importSheet.pasteField().fill(text)
  await button(CONTINUE).click()
}

it.each<{
  name: string
  import_source: ImportSource
  open: () => Promise<void>
  openAnother: () => Promise<void>
  openAgain: () => Promise<void>
}>([
  {
    name: 'a pasted table',
    import_source: 'paste',
    open: () => importSheet.paste(TABLE),
    openAnother: () => pasteTable('Name\tOther\nSally Ann\tx'),
    openAgain: () => pasteTable(TABLE),
  },
  {
    name: 'a tab of a workbook',
    import_source: 'file',
    open: async () => {
      await dropTwoTabs()
      await button('Tab 0').click()
    },
    openAnother: () => button('Tab 1').click(),
    openAgain: () => button('Tab 0').click(),
  },
])('reports one review for $name that is opened again after another', async (options) => {
  const { import_source, open, openAnother, openAgain } = options
  const analytics = recordingAnalytics()
  mountImport({ analytics })
  await open()
  await button(CONTINUE).click()
  await expect.element(button(addTunesLabel(1))).toBeEnabled()
  await button(BACK).click()
  for (const openNext of [openAnother, openAgain]) {
    await button(BACK).click()
    await openNext()
    await expect.element(column('Other', 'dont_import')).toBeVisible()
  }
  await button(CONTINUE).click()
  await button(addTunesLabel(1)).click()
  await expect.element(button(IMPORT_ANOTHER_LIST)).toBeVisible()
  const reviewed = analytics.sends().filter(({ name }) => name === 'import_reviewed')
  expect(reviewed).toMatchObject([{ props: { import_source, reader: 'table' } }])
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

const PHONE = [390, 844] as const
const WIDE = [1280, 900] as const
const dropTwoTabs = () =>
  drop(
    new File(
      [
        workbookOf({
          rows: '<row><c t="str"><v>Tune</v></c><c t="str"><v>Other</v></c></row><row><c t="str"><v>Lost Girl</v></c><c t="str"><v>x</v></c></row>',
          targets: ['tab.xml', 'tab.xml'],
        }),
      ],
      'tunes.xlsx',
    ),
  )

it.each<[string, readonly [number, number]]>([
  ['phone', PHONE],
  ['large', WIDE],
])('shows an Excel date as a date only in the column of dates: %s', async (_, frame) => {
  await page.viewport(...frame)
  mountImport()
  const name = (text: string) => `<c t="str"><v>${text}</v></c>`
  const days = '<c><v>44960</v></c>'
  const rows = `<row>${name('Tune')}${name('Learned On')}${name('Plays')}</row><row>${name('Lost Girl')}${days}${days}</row>`
  await drop(new File([workbookOf({ rows })], 'tunes.xlsx'))
  const date = dialog().getByText(new RegExp(formatLearnedOn('2023-02-03')))
  await expect.element(column('Learned On', 'learned_on')).toBeVisible()
  await expect.element(date).toBeVisible()
  await expect.element(dialog().getByText(/44960/)).toBeVisible()
  if (frame === PHONE) return
  // Also while no column holds the titles, when the table's own rows show.
  await change('Tune', 'title', COLUMN_TARGET_LABELS.dont_import)
  await expect.element(dialog().getByText(CHOOSE_TITLE_COLUMN)).toBeVisible()
  await expect.element(date).toBeVisible()
})

const changeOther = () => change('Other', 'dont_import', COLUMN_TARGET_LABELS.notes)
const dropAnother = () => dropCsv('Name', 'Forked Deer')

it.each<{
  step: string
  frame: readonly [number, number]
  changeColumns: () => Promise<void>
  /** Shows only while the changed columns are still there. */
  kept: () => Locator
  leave: () => Promise<void>
  /** Shows once the step was taken. */
  next: () => Locator
}>([
  {
    step: 'another file, after a new target',
    frame: PHONE,
    changeColumns: changeOther,
    kept: () => column('Other', 'notes'),
    leave: dropAnother,
    next: () => column('Name', 'title'),
  },
  {
    step: 'another file, after the switch for the names',
    frame: PHONE,
    changeColumns: toggleColumnNames,
    kept: () => column(unnamedColumn(2), 'dont_import'),
    leave: dropAnother,
    next: () => column('Name', 'title'),
  },
  {
    step: 'another file, over the tunes',
    frame: WIDE,
    changeColumns: changeOther,
    kept: () => column('Other', 'notes'),
    leave: dropAnother,
    next: () => column('Name', 'title'),
  },
  {
    step: 'another tab',
    frame: PHONE,
    changeColumns: async () => {
      await changeOther()
      await button(BACK).click()
    },
    kept: () => button('Tab 0'),
    leave: () => button('Tab 1').click(),
    next: () => column('Other', 'dont_import'),
  },
])('asks before chosen columns are lost to $step', async (options) => {
  const { frame, changeColumns, kept, leave, next } = options
  await page.viewport(...frame)
  mountImport()
  if (options.step === 'another tab') {
    await dropTwoTabs()
    await button('Tab 0').click()
  } else await dropCsv('Tune,Other', 'Lost Girl,x')
  await expect.element(column('Other', 'dont_import')).toBeVisible()
  await changeColumns()
  await leave()
  const question = page.getByRole('alertdialog', { name: DISCARD_IMPORT_TITLE })
  await question.getByRole('button', { name: CANCEL }).click()
  await expect.element(question).not.toBeInTheDocument()
  await expect.element(kept()).toBeVisible()
  await leave()
  await importSheet.discardReview()
  await expect.element(next()).toBeVisible()
})

it('reports the review and the import after a changed column replaced an edited review', async () => {
  await page.viewport(...WIDE)
  const analytics = recordingAnalytics()
  mountImport({ analytics })
  await dropCsv('Tune,Tuning', 'Lost Girl,AEAE')
  await dialog().getByRole('textbox', { name: TITLE_FIELD, exact: true }).fill('Edited')
  await change('Tuning', 'choose_instrument', fullTuningLabel('violin'))
  await importSheet.discardReview()
  await button(addTunesLabel(1)).click()
  await expect.element(button(IMPORT_ANOTHER_LIST)).toBeVisible()
  const read = { import_source: 'file', reader: 'table', count_bucket: '1-9' }
  const [, , ...sends] = analytics.sends()
  expect(sends).toMatchObject([
    { name: 'import_reviewed', props: read },
    { name: 'import_completed', props: read },
  ])
})

it('asks nothing for columns that nobody changed', async () => {
  mountImport()
  await dropCsv('Tune,Other', 'Lost Girl,x')
  await expect.element(column('Other', 'dont_import')).toBeVisible()
  await dropAnother()
  await expect.element(column('Name', 'title')).toBeVisible()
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
