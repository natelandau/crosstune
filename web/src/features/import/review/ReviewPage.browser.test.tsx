import { page, userEvent } from 'vitest/browser'
import { beforeEach, describe, expect, it } from 'vitest'
import { TITLE_FIELD } from '../../tune/tuneFormCopy'
import { createTune, setArchived } from '../../../commands/tunes'
import { INSTRUMENT_LABELS } from '../../../constants'
import type { CrosstuneDb } from '../../../db/schema'
import { openTestDb } from '../../../test/db'
import { dataProviders } from '../../../test/providers'
import { renderWithProviders } from '../../../test/render'
import { CONTINUE, DONE } from '../../../ui/confirmCopy'
import {
  KEEP_BOTH,
  MERGE_ALL,
  MERGE_WITH_WHICH,
  NO_TUNINGS,
  PASTE,
  PASTE_LABEL,
  REVIEW,
  editTuneName,
  importDoneTitle,
  includeLabel,
  keepBothName,
  leftToChooseText,
  mergeName,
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

  it('one tuning answer fills every row', async () => {
    const db = openTestDb()
    await review(db, ['Lost Girl AEAE', 'Sally Ann GDGD'])
    await expect.element(left(1)).toBeVisible()
    await expect.element(button(NO_TUNINGS)).toBeVisible()
    await dialog()
      .getByRole('button', { name: new RegExp(`^${INSTRUMENT_LABELS.violin}`) })
      .click()
    await button(writeTunesLabel(2, 0)).click()
    await expect
      .poll(async () => (await storedTunes(db)).map(({ tunings }) => Object.keys(tunings)))
      .toEqual([['violin'], ['violin']])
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
  ;(include('Lost Girl').element() as HTMLElement).focus()
  await userEvent.keyboard(' ')
  await expect.element(dialog().getByText(KEEP_BOTH, { exact: true })).not.toBeInTheDocument()
  await expect.element(button(writeTunesLabel(1, 0))).toBeEnabled()
  // The row went to another group, and a keyboard goes on from it.
  await expect.element(include('Lost Girl')).toHaveFocus()
  await toggle('Lost Girl')
  await expect.element(left(1)).toBeVisible()
})
