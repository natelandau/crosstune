import { page, userEvent } from 'vitest/browser'
import { expect, it } from 'vitest'
import { createTune, deleteTune } from '../../commands/tunes'
import type { CrosstuneDb } from '../../db/schema'
import { ADD_PART_MODE, DETAIL_LABELS, PART_MODE_LABELS } from './detailFields'
import { EDIT_TUNE_TITLE, SAVE_TUNE, TITLE_FIELD } from './tuneFormCopy'
import { ADD_LYRICS, LYRICS_SECTION } from './tuneScreenCopy'
import { openTuneForm } from '../../test/tuneForm'
import { openTestDb } from '../../test/db'
import { CANCEL, DONE } from '../../ui/confirmCopy'
import { NOT_SET } from '../../ui/fieldCopy'
import { pressBackdrop } from '../../test/pressPage'
import { renderApp } from '../../test/renderApp'
import { seen } from '../../test/events'
import { typeDate } from '../../test/dateField'
import { CHANGE_EVERYWHERE, NAME_LABEL, renameTitle } from '../names/namesCopy'

const PHONE = { width: 390, height: 844 }

const sheet = (name: string) => page.getByRole('dialog', { name })
const titleField = (name = EDIT_TUNE_TITLE) =>
  sheet(name).getByRole('textbox', { name: TITLE_FIELD })
const primary = (name: string, label: string) =>
  sheet(name).getByRole('button', { name: label, exact: true })
/** The Details row of a names field, which opens its editor. */
const namesRow = (label: string) =>
  sheet(EDIT_TUNE_TITLE).getByRole('button', { name: new RegExp(`^${label},`) })
const nameField = (label: string) =>
  page.getByRole('dialog', { name: label }).getByRole('textbox', { name: NAME_LABEL })
/** Closes a names editor with Done, which keeps what it holds. */
async function closeEditor(label: string) {
  await sheet(label).getByRole('button', { name: DONE, exact: true }).click()
  await expect.element(sheet(label)).not.toBeInTheDocument()
}

async function editTune(
  db: CrosstuneDb,
  tune: Parameters<typeof createTune>[1],
  density: 'pointer' | 'touch' = 'pointer',
  user: Partial<Parameters<typeof createTune>[2]> = {},
) {
  const { tuneId } = await createTune(db, tune, {
    learned_from_names: [],
    status: 'learning',
    ...user,
  })
  const app = await renderApp({ path: `/catalog/${tuneId}`, db, frame: PHONE, density })
  await openTuneForm()
  await expect.element(titleField(EDIT_TUNE_TITLE)).toHaveValue(tune.title)
  return { ...app, tuneId }
}

it('keeps typed work through Escape and a backdrop tap, and Cancel discards it', async () => {
  const db = openTestDb()
  const { tuneId } = await editTune(db, { composer_names: [], title: 'Forked Deer' })
  await titleField().fill('Forked Deer Reel')

  const escapes = seen('keyup', (event) => (event as KeyboardEvent).key === 'Escape')
  await userEvent.keyboard('{Escape}')
  await expect.poll(escapes).toBe(1)
  const clicks = seen('click')
  await pressBackdrop()
  await expect.poll(clicks).toBe(1)
  await expect.element(titleField()).toHaveValue('Forked Deer Reel')

  await sheet(EDIT_TUNE_TITLE).getByRole('button', { name: CANCEL }).click()
  await expect.element(sheet(EDIT_TUNE_TITLE)).not.toBeInTheDocument()
  expect((await db.tunes.get(tuneId))?.title).toBe('Forked Deer')
})

it('closes on Escape while it holds no typed work', async () => {
  const db = openTestDb()
  await editTune(db, { composer_names: [], title: 'Forked Deer' })
  await userEvent.keyboard('{Escape}')
  await expect.element(sheet(EDIT_TUNE_TITLE)).not.toBeInTheDocument()
})

it('takes a value typed straight into an open vocabulary', async () => {
  const db = openTestDb()
  const { tuneId } = await editTune(db, {
    composer_names: [],
    title: 'Old Joe Clark',
    tune_type: 'reel',
  })
  const form = sheet(EDIT_TUNE_TITLE)
  const type = form.getByRole('combobox', { name: DETAIL_LABELS.tune_type })
  await expect.element(type).toHaveValue('reel')
  await type.fill('slip reel')
  await expect.element(type).toHaveValue('slip reel')
  await primary(EDIT_TUNE_TITLE, SAVE_TUNE).click()
  await expect.element(form).not.toBeInTheDocument()
  await expect.poll(async () => (await db.tunes.get(tuneId))?.tune_type).toBe('slip reel')
})

it('empties an open vocabulary when its text is deleted', async () => {
  const db = openTestDb()
  const { tuneId } = await editTune(db, {
    composer_names: [],
    title: 'Old Joe Clark',
    tune_type: 'reel',
  })
  const form = sheet(EDIT_TUNE_TITLE)
  const type = form.getByRole('combobox', { name: DETAIL_LABELS.tune_type })
  await type.clear()
  await expect.element(type).toHaveValue('')
  await primary(EDIT_TUNE_TITLE, SAVE_TUNE).click()
  await expect.element(form).not.toBeInTheDocument()
  await expect.poll(async () => (await db.tunes.get(tuneId))?.tune_type).toBeNull()
})

it('takes lyrics in their own field and saves them with the tune', async () => {
  const db = openTestDb()
  const { tuneId } = await editTune(db, { composer_names: [], title: 'Cluck Old Hen' })
  const form = sheet(EDIT_TUNE_TITLE)
  // Lyrics are a field of their own, not a row in Details that opens another sheet.
  await expect
    .element(form.getByRole('button', { name: LYRICS_SECTION, exact: true }))
    .not.toBeInTheDocument()
  await form.getByRole('textbox', { name: LYRICS_SECTION }).fill('My old hen\nShe’s a good old hen')
  await primary(EDIT_TUNE_TITLE, SAVE_TUNE).click()
  await expect.element(form).not.toBeInTheDocument()
  await expect
    .poll(async () => (await db.tunes.get(tuneId))?.lyrics)
    .toBe('My old hen\nShe’s a good old hen')
})

it('shows an empty suggested field empty, and takes typing with no pick', async () => {
  const db = openTestDb()
  const { tuneId } = await editTune(db, { composer_names: [], title: 'Cluck Old Hen' })
  const form = sheet(EDIT_TUNE_TITLE)
  const parts = form.getByRole('combobox', { name: DETAIL_LABELS.part_structure })
  await expect.element(parts).toHaveValue('')
  await parts.click()
  await userEvent.keyboard('AABBCCDD')
  await expect.element(parts).toHaveValue('AABBCCDD')
  await userEvent.keyboard('{Tab}')
  await primary(EDIT_TUNE_TITLE, SAVE_TUNE).click()
  await expect.poll(async () => (await db.tunes.get(tuneId))?.part_structure).toBe('AABBCCDD')
})

it('edits Composer and Learned From from their Details rows, and saves them with the form', async () => {
  const db = openTestDb()
  const { tuneId } = await editTune(db, { composer_names: [], title: 'Cluck Old Hen' })
  const form = sheet(EDIT_TUNE_TITLE)
  await expect
    .element(namesRow(DETAIL_LABELS.composer))
    .toHaveAccessibleName(`${DETAIL_LABELS.composer}, ${NOT_SET}`)
  await namesRow(DETAIL_LABELS.composer).click()
  await expect.element(nameField(DETAIL_LABELS.composer)).toHaveFocus()
  await userEvent.keyboard('Ed Haley{Enter}John Salyer{Enter}')
  await closeEditor(DETAIL_LABELS.composer)
  await expect
    .element(namesRow(DETAIL_LABELS.composer))
    .toHaveAccessibleName(`${DETAIL_LABELS.composer}, Ed Haley, John Salyer`)
  await namesRow(DETAIL_LABELS.learned_from).click()
  await expect.element(nameField(DETAIL_LABELS.learned_from)).toHaveFocus()
  // Typed and not added, the name is kept as Done closes the editor.
  await userEvent.keyboard('Henry Reed')
  await closeEditor(DETAIL_LABELS.learned_from)
  expect((await db.tunes.get(tuneId))?.composer_names).toEqual([])
  await primary(EDIT_TUNE_TITLE, SAVE_TUNE).click()
  await expect.element(form).not.toBeInTheDocument()
  await expect
    .poll(async () => (await db.tunes.get(tuneId))?.composer_names)
    .toEqual(['Ed Haley', 'John Salyer'])
  const userTune = await db.user_tunes.where('tune_id').equals(tuneId).first()
  expect(userTune?.learned_from_names).toEqual(['Henry Reed'])
})

it('saves a mode picked for the tune and one for its B part', async () => {
  const db = openTestDb()
  const { tuneId } = await editTune(db, { composer_names: [], title: 'Cluck Old Hen' })
  const form = sheet(EDIT_TUNE_TITLE)
  await form.getByRole('button', { name: new RegExp(`${PART_MODE_LABELS[0]}$`) }).click()
  await page.getByRole('option', { name: 'dorian' }).click()
  await form.getByRole('button', { name: ADD_PART_MODE }).click()
  await form.getByRole('button', { name: new RegExp(PART_MODE_LABELS[1]) }).click()
  await page.getByRole('option', { name: 'major' }).click()
  await primary(EDIT_TUNE_TITLE, SAVE_TUNE).click()
  await expect.poll(async () => (await db.tunes.get(tuneId))?.modes).toEqual(['dorian', 'major'])
})

it('keeps a stored mode this client does not know through a mode pick', async () => {
  const db = openTestDb()
  const { tuneId } = await editTune(db, {
    composer_names: [],
    title: 'Cluck Old Hen',
    modes: ['major', 'lydian'],
  })
  const form = sheet(EDIT_TUNE_TITLE)
  await form.getByRole('button', { name: new RegExp(`${PART_MODE_LABELS[0]}$`) }).click()
  await page.getByRole('option', { name: 'dorian' }).click()
  await primary(EDIT_TUNE_TITLE, SAVE_TUNE).click()
  await expect.poll(async () => (await db.tunes.get(tuneId))?.modes).toEqual(['dorian', 'lydian'])
})

it('picks learned on from a calendar the row opens, and saves it with the form', async () => {
  const db = openTestDb()
  const { tuneId } = await editTune(db, { composer_names: [], title: 'Angeline the Baker' })
  const form = sheet(EDIT_TUNE_TITLE)
  await form.getByRole('button', { name: new RegExp(DETAIL_LABELS.learned_on) }).click()
  const calendar = page.getByRole('dialog', { name: DETAIL_LABELS.learned_on })
  await expect.element(calendar.getByRole('spinbutton').first()).toHaveFocus()
  await typeDate(calendar, { year: 2019, month: 3, day: 14 })
  await userEvent.keyboard('{Enter}')
  await expect.element(calendar).not.toBeInTheDocument()
  await primary(EDIT_TUNE_TITLE, SAVE_TUNE).click()
  await expect.element(form).not.toBeInTheDocument()
  const userTune = () => db.user_tunes.where('tune_id').equals(tuneId).first()
  await expect.poll(async () => (await userTune())?.learned_on).toBe('2019-03-14')
})

it('closes an edit when its tune is deleted elsewhere', async () => {
  const db = openTestDb()
  const { tuneId } = await editTune(db, { composer_names: [], title: 'Soldier’s Joy' })
  await deleteTune(db, tuneId, { deleteRecordings: false })
  await expect.element(sheet(EDIT_TUNE_TITLE)).not.toBeInTheDocument()
})

it('Add Lyrics opens the form with the lyrics field focused', async () => {
  const db = openTestDb()
  const { tuneId } = await createTune(
    db,
    { composer_names: [], title: 'Cluck Old Hen' },
    { learned_from_names: [], status: 'learning' },
  )
  await renderApp({ path: `/catalog/${tuneId}`, db, frame: PHONE })
  await page.getByRole('button', { name: ADD_LYRICS }).click()
  await expect
    .element(sheet(EDIT_TUNE_TITLE).getByRole('textbox', { name: LYRICS_SECTION }))
    .toHaveFocus()
})

it('keeps a name renamed everywhere from one name field renamed in the other on Save', async () => {
  const db = openTestDb()
  const { tuneId } = await editTune(
    db,
    { composer_names: ['Ed Haley'], title: 'Cluck Old Hen' },
    'pointer',
    { learned_from_names: ['Ed Haley'] },
  )
  const form = sheet(EDIT_TUNE_TITLE)
  await namesRow(DETAIL_LABELS.composer).click()
  const editor = page.getByRole('dialog', { name: DETAIL_LABELS.composer })
  await editor.getByRole('button', { name: 'Ed Haley', exact: true }).click()
  const rename = page.getByRole('dialog', { name: renameTitle('Ed Haley') })
  await rename.getByRole('textbox', { name: NAME_LABEL }).fill('Edward Haley')
  await rename.getByRole('button', { name: CHANGE_EVERYWHERE }).click()
  await expect.element(rename).not.toBeInTheDocument()
  await closeEditor(DETAIL_LABELS.composer)
  await expect
    .element(namesRow(DETAIL_LABELS.learned_from))
    .toHaveAccessibleName(`${DETAIL_LABELS.learned_from}, Edward Haley`)
  await primary(EDIT_TUNE_TITLE, SAVE_TUNE).click()
  await expect.element(form).not.toBeInTheDocument()
  expect((await db.tunes.get(tuneId))?.composer_names).toEqual(['Edward Haley'])
  const userTune = await db.user_tunes.where('tune_id').equals(tuneId).first()
  expect(userTune?.learned_from_names).toEqual(['Edward Haley'])
})
