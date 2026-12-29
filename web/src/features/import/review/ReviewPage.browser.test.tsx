import { page, userEvent } from 'vitest/browser'
import { beforeEach, describe, expect, it } from 'vitest'
import { TITLE_FIELD } from '../../tune/tuneFormCopy'
import { createTune, setArchived } from '../../../commands/tunes'
import type { Instrument } from '../../../api/vocabulary'
import { setInstruments } from '../../../commands/settings'
import { BANJO_NAME, INSTRUMENT_LABELS } from '../../../constants'
import type { CrosstuneDb } from '../../../db/schema'
import { openTestDb } from '../../../test/db'
import { dataProviders } from '../../../test/providers'
import { renderWithProviders } from '../../../test/render'
import { CONTINUE, DONE } from '../../../ui/confirmCopy'
import { NOT_SET } from '../../../ui/fieldCopy'
import {
  ANOTHER_INSTRUMENT,
  KEEP_BOTH,
  MERGE_ALL,
  MERGE_WITH_WHICH,
  NOTHING_LEFT_TO_CHOOSE,
  NO_TUNINGS,
  PASTE,
  PASTE_LABEL,
  REVIEW,
  TUNING_LABEL,
  answerResult,
  changeInstrumentName,
  editTuneName,
  importDoneTitle,
  includeLabel,
  keepBothName,
  keepBothNote,
  keyOfTune,
  leftToChooseText,
  mergeName,
  moreDetailsName,
  repeatedTuneName,
  writeTunesLabel,
} from '../importCopy'
import { ImportSheet } from '../ImportSheet'

const dialog = () => page.getByRole('dialog')
const button = (name: string) => dialog().getByRole('button', { name, exact: true })
const include = (title: string) => dialog().getByRole('checkbox', { name: includeLabel(title) })
const merge = (title: string) => button(mergeName(title))
const keepBoth = (title: string) => button(keepBothName(title))
const left = (n: number) => dialog().getByText(leftToChooseText(n))

const FRAMES = [
  ['phone', 390, 844],
  ['large', 1280, 900],
] as const

beforeEach(() => page.viewport(390, 844))

const catalogTune = (db: CrosstuneDb, title: string, key: string | null = null) =>
  createTune(db, { title, key, composer_names: [] }, { status: 'known', learned_from_names: [] })

/** Pastes the lines and continues to the review. */
async function review(db: CrosstuneDb, lines: string[]) {
  const Data = dataProviders({ db })
  renderWithProviders(
    <Data>
      <ImportSheet open entry="settings" onClosed={() => {}} />
    </Data>,
  )
  await dialog()
    .getByRole('button', { name: new RegExp(`^${PASTE} `) })
    .click()
  await dialog().getByRole('textbox', { name: PASTE_LABEL }).fill(lines.join('\n'))
  await button(CONTINUE).click()
  await expect.element(page.getByRole('dialog', { name: REVIEW })).toBeVisible()
}

// The checkbox's input is visually hidden under its box, so a press lands on the row's label.
async function toggle(title: string) {
  await expect.element(include(title)).toBeInTheDocument()
  await page.elementLocator(include(title).element().closest('label')!).click()
}

async function storedTunes(db: CrosstuneDb) {
  const tunes = await db.tunes.toArray()
  return tunes.map(({ title, key, tunings }) => ({ title, key, tunings }))
}

describe.each(FRAMES)('on a %s screen', (_, width, height) => {
  beforeEach(() => page.viewport(width, height))

  it('Add waits for every answer, then merges and adds', async () => {
    const db = openTestDb()
    await catalogTune(db, 'Lost Girl')
    await catalogTune(db, 'Sally Ann')
    await review(db, ['Lost Girl - A', 'Sally Ann - D', 'Red Haired Boy'])
    await expect.element(left(2)).toBeVisible()
    await merge('Lost Girl').click()
    await expect.element(left(1)).toBeVisible()
    await expect.element(button(writeTunesLabel(1, 1))).toBeDisabled()
    await keepBoth('Sally Ann').click()
    await button(writeTunesLabel(2, 1)).click()
    await expect
      .element(dialog().getByRole('heading', { name: importDoneTitle(2, 1) }))
      .toBeVisible()
    const stored = (await storedTunes(db)).map(({ title, key }) => `${title} ${key}`)
    expect(stored.toSorted()).toEqual([
      'Lost Girl A',
      'Red Haired Boy null',
      'Sally Ann D',
      'Sally Ann null',
    ])
  })

  const answer = (name: string) => dialog().getByRole('button', { name: new RegExp(`^${name}`) })
  const pickAnother = async (name: string) => {
    await answer(ANOTHER_INSTRUMENT).click()
    await page.getByRole('menuitemradio', { name, exact: true }).click()
    await expect.element(answer(`${ANOTHER_INSTRUMENT} ?${name}$`)).toBeVisible()
  }
  it.each<[string, Instrument[], Instrument, () => Promise<void>]>([
    ['with a tuning of its own', [], 'violin', () => answer(INSTRUMENT_LABELS.violin).click()],
    [
      'by the name its player uses',
      ['five_string_banjo'],
      'five_string_banjo',
      () => pickAnother(BANJO_NAME),
    ],
  ])('an instrument %s fills every row', async (_, played, instrument, choose) => {
    const db = openTestDb()
    await setInstruments(db, 'user_1', played)
    await review(db, ['Lost Girl AEAE', 'Sally Ann GDGD'])
    await expect.element(left(1)).toBeVisible()
    await expect.element(button(NO_TUNINGS)).toBeVisible()
    await expect.element(button(writeTunesLabel(2, 0))).toBeDisabled()
    await choose()
    await button(writeTunesLabel(2, 0)).click()
    await expect
      .poll(async () => (await storedTunes(db)).map(({ tunings }) => Object.keys(tunings)))
      .toEqual([[instrument], [instrument]])
  })
})

it('Merge All leaves a question with two matches open', async () => {
  const db = openTestDb()
  await catalogTune(db, 'Lost Girl')
  await catalogTune(db, 'Sally Ann', 'A')
  const { userTuneId } = await catalogTune(db, 'Sally Ann', 'D')
  await setArchived(db, userTuneId, true)
  await review(db, ['Lost Girl', 'Sally Ann'])
  await button(MERGE_ALL).click()
  await expect.element(left(1)).toBeVisible()
  await expect.element(merge('Lost Girl')).toHaveAttribute('aria-pressed', 'true')
  await merge('Sally Ann').click()
  await expect.element(page.getByRole('menu', { name: MERGE_WITH_WHICH })).toBeVisible()
  await page.getByRole('menuitemradio').nth(1).click()
  await button(writeTunesLabel(0, 2)).click()
  await expect.element(dialog().getByRole('heading', { name: importDoneTitle(0, 2) })).toBeVisible()
  expect((await db.user_tunes.toArray()).every((row) => !row.archived_at)).toBe(true)
})

it('an edited title is asked about again', async () => {
  const db = openTestDb()
  await catalogTune(db, 'Lost Girl')
  await catalogTune(db, 'Sally Ann')
  await review(db, ['Lost Girl'])
  await merge('Lost Girl').click()
  await expect.element(button(writeTunesLabel(0, 1))).toBeEnabled()
  await button(editTuneName('Lost Girl')).click()
  const title = dialog().getByRole('textbox', { name: TITLE_FIELD, exact: true })
  await title.fill('Sally Ann')
  await button(DONE).click()
  await expect.element(left(1)).toBeVisible()
  await expect.element(merge('Sally Ann')).toHaveAttribute('aria-pressed', 'false')
})

it('an edit of a tuning stays on the instrument it went to, and keeps the link', async () => {
  const db = openTestDb()
  const url = 'https://www.youtube.com/watch?v=abcdefghijk'
  await review(db, [`Lost Girl gDGCD ${url}`])
  await button(editTuneName('Lost Girl')).click()
  const label = INSTRUMENT_LABELS.five_string_banjo
  await dialog()
    .getByRole('combobox', { name: new RegExp(label) })
    .fill('gCGCD')
  // Leaves the field, whose suggestions hide the rest of the page while they show.
  await userEvent.keyboard('{Tab}')
  await button(DONE).click()
  await button(writeTunesLabel(1, 0)).click()
  await expect
    .poll(async () => (await storedTunes(db)).map(({ tunings }) => tunings))
    .toEqual([{ five_string_banjo: { tuning: 'gCGCD' } }])
  const links = await db.recording_links.toArray()
  expect(links.map((link) => [link.provider_ref, link.title])).toEqual([['abcdefghijk', null]])
})

it('an unchecked row asks nothing', async () => {
  const db = openTestDb()
  await catalogTune(db, 'Lost Girl')
  await review(db, ['Lost Girl', 'Red Haired Boy'])
  await expect.element(dialog().getByText(KEEP_BOTH, { exact: true })).toBeVisible()
  await expect.element(button(writeTunesLabel(1, 0))).toBeDisabled()
  ;(include('Lost Girl').element() as HTMLElement).focus()
  await userEvent.keyboard(' ')
  await expect.element(dialog().getByText(KEEP_BOTH, { exact: true })).not.toBeInTheDocument()
  await expect.element(button(writeTunesLabel(1, 0))).toBeEnabled()
  // The row went to another group, and a keyboard goes on from it.
  await expect.element(include('Lost Girl')).toHaveFocus()
  await toggle('Lost Girl')
  await expect.element(left(1)).toBeVisible()
})

describe('an open row of the table', () => {
  beforeEach(() => page.viewport(1280, 900))
  const tuningField = (instrument: Instrument) =>
    dialog().getByRole('combobox', { name: new RegExp(INSTRUMENT_LABELS[instrument]) })

  it('shows the tuning on the instrument that the person changed it to', async () => {
    const db = openTestDb()
    await review(db, ['Lost Girl gDGCD'])
    await button(moreDetailsName('Lost Girl')).click()
    await expect.element(tuningField('five_string_banjo')).toBeVisible()
    await button(changeInstrumentName('five_string_banjo', new Set())).click()
    await page.getByRole('menuitemradio', { name: INSTRUMENT_LABELS.violin, exact: true }).click()
    await expect.element(button(changeInstrumentName('violin', new Set()))).toBeVisible()
    await expect.element(tuningField('five_string_banjo')).not.toBeInTheDocument()
    await tuningField('violin').fill('AEAE')
    await userEvent.keyboard('{Tab}')
    await button(writeTunesLabel(1, 0)).click()
    await expect
      .poll(async () => (await storedTunes(db)).map(({ tunings }) => tunings))
      .toEqual([{ violin: { tuning: 'AEAE' } }])
  })

  it('keeps the tuning while the row is unchecked', async () => {
    await review(openTestDb(), ['Lost Girl gDGCD'])
    await button(moreDetailsName('Lost Girl')).click()
    const banjo = tuningField('five_string_banjo')
    await expect.element(banjo).toBeVisible()
    const shown = (banjo.element() as HTMLInputElement).value
    await toggle('Lost Girl')
    await expect.element(include('Lost Girl')).not.toBeChecked()
    await expect.element(banjo).toHaveValue(shown)
  })

  it('keeps the field that the person types in', async () => {
    await review(openTestDb(), ['Lost Girl'])
    await button(moreDetailsName('Lost Girl')).click()
    const tuning = dialog().getByRole('textbox', { name: TUNING_LABEL, exact: true })
    await tuning.click()
    await userEvent.keyboard('gDGCD')
    await expect.element(tuning).toHaveFocus()
    await expect.element(tuning).toHaveValue('gDGCD')
  })
})

it('a row that another merged into shows its own values', async () => {
  await page.viewport(1280, 900)
  await review(openTestDb(), ['Sally Ann', 'Sally Ann - D'])
  const first = repeatedTuneName('Sally Ann', 1)
  const second = repeatedTuneName('Sally Ann', 2)
  await merge(second).click()
  await expect.element(button(writeTunesLabel(1, 0))).toBeEnabled()
  await expect.element(button(keyOfTune(first))).toHaveAccessibleDescription(NOT_SET)
  await expect.element(button(keyOfTune(second))).toHaveAccessibleDescription('D')
})

it('a screen reader hears only the answer that holds now', async () => {
  const db = openTestDb()
  await catalogTune(db, 'Lost Girl')
  await catalogTune(db, 'Sally Ann')
  await review(db, ['Lost Girl', 'Sally Ann'])
  const said = dialog()
    .getByRole('status')
    .filter({ hasText: answerResult('Lost Girl', keepBothNote('Lost Girl', 1)) })
  await keepBoth('Lost Girl').click()
  await expect.element(said).toBeInTheDocument()
  await button(MERGE_ALL).click()
  await expect.element(merge('Lost Girl')).toHaveAttribute('aria-pressed', 'true')
  await expect.element(said).not.toBeInTheDocument()
  await keepBoth('Lost Girl').click()
  await expect.element(said).toBeInTheDocument()
})

it('names each title field of the table when a title repeats', async () => {
  await page.viewport(1280, 900)
  await review(openTestDb(), ['Sally Ann - A', 'Red Haired Boy', 'Sally Ann - D'])
  const field = (name: string) => dialog().getByRole('textbox', { name, exact: true })
  await expect.element(field(repeatedTuneName(TITLE_FIELD, 1))).toHaveValue('Sally Ann')
  await expect.element(field(TITLE_FIELD)).toHaveValue('Red Haired Boy')
  await expect.element(field(repeatedTuneName(TITLE_FIELD, 3))).toHaveValue('Sally Ann')
})

it('a screen reader hears what an answer does, and that none is left', async () => {
  const db = openTestDb()
  await catalogTune(db, 'Lost Girl')
  await review(db, ['Lost Girl'])
  await keepBoth('Lost Girl').click()
  const said = answerResult('Lost Girl', keepBothNote('Lost Girl', 1))
  await expect.element(dialog().getByRole('status').filter({ hasText: said })).toBeInTheDocument()
  await expect
    .element(dialog().getByRole('status').filter({ hasText: NOTHING_LEFT_TO_CHOOSE }))
    .toBeInTheDocument()
})
