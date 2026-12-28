import { page, userEvent } from 'vitest/browser'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import type { AIFoundTune, ReadAllowance, ReadRequest } from '../../../api/types'
import { setAIAllowed, settingsId } from '../../../commands/settings'
import type { CrosstuneDb } from '../../../db/schema'
import { isAIAllowed, type AIReadKind } from '../../../db/types'
import type { AIReadOutcome, SyncEngine } from '../../../sync/types'
import { openTestDb } from '../../../test/db'
import { importSheet, mountImport, storedTitles } from '../../../test/importSheet'
import { testSession } from '../../../test/providers'
import { BACK, CANCEL, CONTINUE, DONE } from '../../../ui/confirmCopy'
import { usePremiumSheet } from '../../plan/PremiumSheetProvider'
import { TRY_AGAIN } from '../../recordings/export/exportCopy'
import { unreadableFilesMessage } from '../../scans/scanCopy'
import {
  ADD_PAGE,
  ALLOW_AND_CONTINUE,
  CHOOSE_PHOTOS,
  DAY_LIMIT_REACHED,
  DISCARD_IMPORT_TITLE,
  FILE,
  GET_PREMIUM,
  IMPORT_OFFLINE,
  IMPORT_TUNES,
  LINE_AS_WRITTEN,
  NEXT_PAGE,
  NO_TUNES_ON_PAGE,
  NOT_NOW,
  PAGE_FAILED,
  PASTE,
  PHOTOS,
  READ_PHOTOS_QUESTION,
  READ_TEXT_QUESTION,
  REVIEW,
  TAKE_PHOTO,
  addTunesLabel,
  editTuneName,
  freeReadsText,
  freeReadsUsedText,
  photoPageName,
  photosLeftOutText,
  readingPageText,
  removePageName,
  retryPageName,
} from '../importCopy'

vi.mock('../../plan/PremiumSheetProvider', { spy: true })

const { button, dialog, pageNamed, paste, pasteField } = importSheet

/** Three titles on one line, which the rules cannot split with certainty. */
const UNTIDY = 'Cluck Old Hen, Sally Ann, Lost Girl'

const FREE: ReadAllowance = {
  used: 0,
  limit: 3,
  photo_pages_this_month: 0,
  photo_pages_per_month: null,
  month_resets_on: null,
}
const PREMIUM: ReadAllowance = {
  used: 12,
  limit: null,
  photo_pages_this_month: 10,
  photo_pages_per_month: 100,
  month_resets_on: '2027-01-01',
}

const tune = (title: string, fields: Partial<AIFoundTune> = {}): AIFoundTune => ({
  title,
  key: null,
  modes: [],
  tuning: null,
  status: null,
  genre: null,
  tune_type: null,
  learned_from_names: [],
  performer: null,
  url: null,
  hard_to_read: false,
  position: null,
  not_imported: [],
  ...fields,
})
const found = (...titles: string[]): AIReadOutcome => ({
  kind: 'ok',
  tunes: titles.map((title) => tune(title)),
})

beforeEach(() => page.viewport(390, 844))

/** An engine whose reads end only when the test answers them, by the order they were sent. */
function heldReads(allowance: ReadAllowance | null = FREE) {
  const sent: { request: ReadRequest; signal: AbortSignal }[] = []
  const answers: ((outcome: AIReadOutcome) => void)[] = []
  const readTunes: SyncEngine['readTunes'] = (request, signal) => {
    sent.push({ request, signal })
    return new Promise((resolve) => answers.push(resolve))
  }
  const readAllowance = vi.fn(async () => allowance)
  return {
    engine: { readTunes, readAllowance },
    sent,
    answer: async (index: number, outcome: AIReadOutcome) => {
      await expect.poll(() => answers.length).toBeGreaterThan(index)
      answers[index]!(outcome)
    },
  }
}

async function dbThatAllows(...kinds: AIReadKind[]): Promise<CrosstuneDb> {
  const db = openTestDb()
  for (const kind of kinds) await setAIAllowed(db, testSession.userId, kind, true)
  return db
}

/** A photo whose width tells it from the others once it is sent. */
async function photo(name: string, width = 60): Promise<File> {
  const canvas = new OffscreenCanvas(width, 80)
  canvas.getContext('2d')!.fillRect(0, 0, 60, 40)
  return new File([await canvas.convertToBlob({ type: 'image/jpeg' })], name, {
    type: 'image/jpeg',
  })
}

async function widthOf({ image_base64 }: ReadRequest): Promise<number> {
  const response = await fetch(`data:image/jpeg;base64,${image_base64}`)
  return (await createImageBitmap(await response.blob())).width
}

const source = (title: string) => dialog().getByRole('button', { name: new RegExp(`^${title} `) })
const question = (name: string) => dialog().getByRole('heading', { name })
const pageImage = (index: number) => dialog().getByRole('img', { name: photoPageName(index) })
const removeButton = (index: number) => button(removePageName(index))

/** Gives photos to the picker of the photos page. */
async function choose(...files: File[]) {
  const picker = () => document.querySelector<HTMLInputElement>('input[type="file"][multiple]')
  await expect.poll(picker).not.toBeNull()
  await userEvent.upload(picker()!, files)
}

/** Drops the files together, as a drag from the desktop does. */
async function drop(...files: File[]) {
  await expect.element(dialog()).toBeVisible()
  const dataTransfer = new DataTransfer()
  for (const file of files) dataTransfer.items.add(file)
  window.dispatchEvent(new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer }))
}

/** Waits long enough for a page that wrongly goes on to be made ready and sent. */
const queueSettled = () => new Promise((resolve) => setTimeout(resolve, 200))

describe('photos', () => {
  it('photos ask permission once, then read and review', async () => {
    const reads = heldReads()
    const { db } = mountImport({ engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await expect.element(question(READ_PHOTOS_QUESTION)).toBeVisible()
    await button(ALLOW_AND_CONTINUE).click()
    await expect.element(pageNamed(PHOTOS)).toBeVisible()
    await choose(await photo('a.jpg'), await photo('b.jpg'))
    await expect.element(pageImage(1)).toBeVisible()
    expect(reads.sent).toEqual([])

    await button(CONTINUE).click()
    await expect.element(dialog().getByRole('group', { name: readingPageText(1, 2) })).toHaveFocus()
    // The second page is read first, and still comes after the first.
    await reads.answer(1, found('Sally Ann'))
    await expect.element(dialog().getByText('Sally Ann')).toBeVisible()
    await reads.answer(0, found('Lost Girl'))
    await expect.element(pageNamed(REVIEW)).toBeVisible()
    const rows = dialog().getByRole('button', { name: /^Edit / })
    expect(rows.elements().map((row) => row.getAttribute('aria-label'))).toEqual(
      ['Lost Girl', 'Sally Ann'].map(editTuneName),
    )

    // The same pages are never read again.
    await button(BACK).click()
    await expect.element(pageImage(0)).toBeVisible()
    await button(CONTINUE).click()
    await button(addTunesLabel(2)).click()
    await expect.poll(() => storedTitles(db)).toEqual(['Lost Girl', 'Sally Ann'])
    expect(reads.sent).toHaveLength(2)
    expect(reads.sent.every(({ request }) => request.image_base64?.startsWith('/9j/'))).toBe(true)
  })

  it('asks no more once it is allowed', async () => {
    const reads = heldReads()
    mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(TAKE_PHOTO).click()
    await expect.element(button(CHOOSE_PHOTOS)).toBeVisible()
  })

  it('Not Now sends nothing', async () => {
    const reads = heldReads()
    const { db } = mountImport({ engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await button(NOT_NOW).click()
    await expect.element(source(CHOOSE_PHOTOS)).toBeVisible()
    const row = await db.user_settings.get(settingsId(testSession.userId))
    expect(isAIAllowed(row, 'photos')).toBe(false)
    expect(reads.sent).toEqual([])
  })

  it('dropped photos ask first and are kept', async () => {
    const reads = heldReads()
    mountImport({ engine: reads.engine })
    await drop(await photo('a.jpg'), await photo('b.jpg'))
    await expect.element(question(READ_PHOTOS_QUESTION)).toBeVisible()
    await button(ALLOW_AND_CONTINUE).click()
    await expect.element(pageImage(1)).toBeVisible()
    expect(reads.sent).toEqual([])
  })

  it('photos dropped offline are refused with the reason', async () => {
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
    mountImport({ db: await dbThatAllows('photos') })
    await importSheet.openPaste()
    await drop(await photo('a.jpg'))
    await expect.element(dialog().getByRole('alert')).toHaveTextContent(IMPORT_OFFLINE)
    await expect.element(pasteField()).toBeVisible()
  })

  it('the fourth page is refused with Get Premium', async () => {
    const open = vi.fn()
    vi.mocked(usePremiumSheet).mockReturnValue({ open, checkout: async () => {} })
    const reads = heldReads()
    const { onClosed } = mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await expect.element(dialog().getByText(/3 free AI reads left/)).toBeVisible()
    await choose(
      await photo('a.jpg'),
      await photo('b.jpg'),
      await photo('c.jpg'),
      await photo('d.jpg'),
    )
    await expect.element(pageImage(2)).toBeVisible()
    await expect.element(pageImage(3)).not.toBeInTheDocument()
    await expect.element(button(ADD_PAGE)).toHaveAttribute('aria-disabled', 'true')
    await button(GET_PREMIUM).click()
    await importSheet.discardReview()
    // The import is gone before the plan opens, so its checkout never opens under a sheet.
    await expect.poll(() => open.mock.calls.length).toBe(1)
    expect(onClosed).toHaveBeenCalledTimes(1)
  })

  it('a removed photo is not sent, and the others are numbered again', async () => {
    const reads = heldReads()
    mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    const chooseThree = async () =>
      choose(await photo('a.jpg', 50), await photo('b.jpg', 60), await photo('c.jpg', 70))
    await chooseThree()
    await expect.element(pageImage(2)).toBeVisible()
    await expect.element(button(ADD_PAGE)).toHaveAttribute('aria-disabled', 'true')

    // The focus goes to the next photo, then to the one before, then to the way to choose others.
    await removeButton(1).click()
    await expect.element(removeButton(1)).toHaveFocus()
    await expect.element(removeButton(2)).not.toBeInTheDocument()
    await expect.element(dialog().getByText(freeReadsText(3, 2), { exact: true })).toBeVisible()
    await expect.element(button(ADD_PAGE)).not.toHaveAttribute('aria-disabled')
    await removeButton(1).click()
    await expect.element(removeButton(0)).toHaveFocus()
    await removeButton(0).click()
    await expect.element(button(CHOOSE_PHOTOS)).toHaveFocus()

    await chooseThree()
    await removeButton(1).click()
    await button(CONTINUE).click()
    await reads.answer(0, found('Lost Girl'))
    await reads.answer(1, found('Sally Ann'))
    await expect.element(pageNamed(REVIEW)).toBeVisible()
    expect(await Promise.all(reads.sent.map(({ request }) => widthOf(request)))).toEqual([50, 70])
  })

  it.each([
    ['the free reads', FREE, 4, photosLeftOutText(3, { kind: 'free', left: 3 })],
    ['one import', PREMIUM, 21, photosLeftOutText(20, { kind: 'import', most: 20 })],
    [
      'the month',
      { ...PREMIUM, photo_pages_this_month: 95 },
      6,
      photosLeftOutText(5, { kind: 'month', left: 5 }),
    ],
  ])('says that some photos were left out by the limit of %s', async (_, allowance, n, text) => {
    const reads = heldReads(allowance)
    mountImport({ engine: reads.engine })
    await expect.element(source(CHOOSE_PHOTOS)).toBeVisible()
    await expect.poll(() => reads.engine.readAllowance.mock.calls.length).toBeGreaterThan(0)
    await queueSettled()
    const one = await photo('a.jpg')
    await drop(...Array.from({ length: n }, () => one))
    await button(ALLOW_AND_CONTINUE).click()
    await expect.element(pageNamed(PHOTOS)).toBeVisible()
    // An alert that is taken away stays for a moment while it fades.
    await queueSettled()
    await expect.element(dialog().getByRole('alert')).toHaveTextContent(text)
  })

  it('with no free reads left the photo rows are off and Premium is offered', async () => {
    mountImport({ engine: heldReads({ ...FREE, used: 3 }).engine })
    await expect.element(dialog().getByText(freeReadsUsedText(3))).toBeVisible()
    await expect.element(button(GET_PREMIUM)).toBeVisible()
    for (const title of [TAKE_PHOTO, CHOOSE_PHOTOS]) {
      await expect.element(source(title)).toBeDisabled()
    }
    await expect.element(source(PASTE)).toBeEnabled()
  })

  it('a page that fails can be read again, and the others stay', async () => {
    const reads = heldReads()
    mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await choose(await photo('a.jpg'), await photo('b.jpg'))
    await button(CONTINUE).click()
    await reads.answer(0, { kind: 'failed' })
    await reads.answer(1, found('Sally Ann'))
    await expect.element(dialog().getByText(PAGE_FAILED, { exact: true })).toBeVisible()
    await expect.element(button(CONTINUE)).toBeEnabled()
    await button(retryPageName(TRY_AGAIN, photoPageName(0))).click()
    await expect.poll(() => dialog().element().contains(document.activeElement)).toBe(true)
    await expect.poll(() => reads.sent.length).toBe(3)
    expect(reads.sent[2]?.request).toEqual(reads.sent[0]?.request)
    await reads.answer(2, found('Lost Girl'))
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    await expect.element(button(editTuneName('Sally Ann'))).toBeVisible()
  })

  it('says when a page has no tunes', async () => {
    const reads = heldReads()
    mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await choose(await photo('a.jpg'))
    await button(CONTINUE).click()
    await reads.answer(0, found())
    await expect.element(dialog().getByText(NO_TUNES_ON_PAGE, { exact: true })).toBeVisible()
    await expect.element(button(BACK)).toBeVisible()
  })

  it('a limit stops the pages that wait, and the tunes that were read stay in reach', async () => {
    const reads = heldReads(PREMIUM)
    mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    const names = ['a.jpg', 'b.jpg', 'c.jpg', 'd.jpg', 'e.jpg']
    await choose(...(await Promise.all(names.map((name) => photo(name)))))
    await button(CONTINUE).click()
    await reads.answer(0, found('Lost Girl'))
    await expect.poll(() => reads.sent.length).toBe(3)
    await reads.answer(1, { kind: 'limit', limit: 'day' })
    await reads.answer(2, { kind: 'limit', limit: 'day' })
    await expect.element(dialog().getByText(DAY_LIMIT_REACHED)).toBeVisible()
    await queueSettled()
    expect(reads.sent).toHaveLength(3)

    await button(CONTINUE).click()
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    // The pages that were not sent are named, with nothing to press while the limit holds.
    await button(BACK).click()
    await expect.element(dialog().getByText(photoPageName(4), { exact: true })).toBeVisible()
    await expect.element(dialog().getByText(DAY_LIMIT_REACHED)).toBeVisible()
    await expect.element(button(retryPageName(TRY_AGAIN, photoPageName(4)))).not.toBeInTheDocument()
    await button(BACK).click()
    await expect.element(button(ADD_PAGE)).toHaveAttribute('aria-disabled', 'true')
    await button(BACK).click()
    await expect.element(dialog().getByText(DAY_LIMIT_REACHED)).toBeVisible()
    await source(CHOOSE_PHOTOS).click()
    await button(CONTINUE).click()
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    expect(reads.sent).toHaveLength(3)
  })

  it('a no between two pages stops the reads and keeps the tunes that were read', async () => {
    const reads = heldReads()
    const db = await dbThatAllows('photos')
    mountImport({ db, engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await choose(await photo('a.jpg'), await photo('b.jpg'), await photo('c.jpg'))
    await button(CONTINUE).click()
    await expect.poll(() => reads.sent.length).toBe(2)
    await setAIAllowed(db, testSession.userId, 'photos', false)
    await reads.answer(0, found('Lost Girl'))
    // It left with a yes, so its answer is kept.
    await reads.answer(1, found('Sally Ann'))
    await expect.element(question(READ_PHOTOS_QUESTION)).toBeVisible()
    expect(reads.sent.map(({ signal }) => signal.aborted)).toEqual([false, false])

    // Only the page that was not sent is sent after a new yes.
    await button(ALLOW_AND_CONTINUE).click()
    await button(CONTINUE).click()
    await reads.answer(2, found('Forked Deer'))
    for (const title of ['Lost Girl', 'Sally Ann', 'Forked Deer']) {
      await expect.element(button(editTuneName(title))).toBeVisible()
    }
    expect(reads.sent).toHaveLength(3)
  })

  it('Try Again after a no asks first', async () => {
    const reads = heldReads()
    const db = await dbThatAllows('photos')
    mountImport({ db, engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await choose(await photo('a.jpg'))
    await button(CONTINUE).click()
    await reads.answer(0, { kind: 'failed' })
    const tryAgain = button(retryPageName(TRY_AGAIN, photoPageName(0)))
    await expect.element(tryAgain).toBeVisible()
    await setAIAllowed(db, testSession.userId, 'photos', false)
    await tryAgain.click()
    await expect.element(question(READ_PHOTOS_QUESTION)).toBeVisible()
    expect(reads.sent).toHaveLength(1)
  })

  it('a photo dropped while pages are read stops no read and sends no page twice', async () => {
    const reads = heldReads()
    mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await choose(await photo('a.jpg'), await photo('b.jpg'))
    await button(CONTINUE).click()
    await expect.poll(() => reads.sent.length).toBe(2)
    await drop(await photo('c.jpg'))
    await queueSettled()
    expect(reads.sent.map(({ signal }) => signal.aborted)).toEqual([false, false])
    await reads.answer(0, found('Lost Girl'))
    await reads.answer(1, found('Sally Ann'))
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    await expect.element(button(editTuneName('Sally Ann'))).toBeVisible()
    expect(reads.sent).toHaveLength(2)
  })

  it('Back during a read keeps the pages that were sent and sends no more', async () => {
    const reads = heldReads()
    mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await choose(await photo('a.jpg'), await photo('b.jpg'), await photo('c.jpg'))
    await button(CONTINUE).click()
    await expect.poll(() => reads.sent.length).toBe(2)
    const allowanceReads = reads.engine.readAllowance.mock.calls.length
    await button(BACK).click()
    await expect.element(pageImage(0)).toBeVisible()
    await reads.answer(0, found('Lost Girl'))
    await queueSettled()
    expect(reads.sent.map(({ signal }) => signal.aborted)).toEqual([false, false])
    // The reads of the first two are spent, so only the third can be removed.
    await expect.element(removeButton(2)).toBeVisible()
    await expect.element(removeButton(0)).not.toBeInTheDocument()
    await expect.element(removeButton(1)).not.toBeInTheDocument()

    // The second page is still being read, so only the third one is sent.
    await button(CONTINUE).click()
    await expect.poll(() => reads.sent.length).toBe(3)
    await reads.answer(1, found('Sally Ann'))
    await reads.answer(2, found('Forked Deer'))
    for (const title of ['Lost Girl', 'Sally Ann', 'Forked Deer']) {
      await expect.element(button(editTuneName(title))).toBeVisible()
    }
    expect(reads.sent).toHaveLength(3)
    expect(reads.engine.readAllowance.mock.calls.length).toBeGreaterThan(allowanceReads)
  })

  it('keeps the edits of a review that a failed page is missing from', async () => {
    const reads = heldReads()
    mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await choose(await photo('a.jpg'), await photo('b.jpg'))
    await button(CONTINUE).click()
    await reads.answer(0, { kind: 'failed' })
    await reads.answer(1, found('Sally Ann'))
    await expect.element(dialog().getByText(PAGE_FAILED, { exact: true })).toBeVisible()
    await button(CONTINUE).click()
    await importSheet.retitle('Sally Ann', 'Sally Ann (A)')
    const edited = button(editTuneName('Sally Ann (A)'))
    // Back leads to the page that can read the photo again, and then to the photos. Both lead on
    // to the edited review, and neither sends a page.
    const tryAgain = button(retryPageName(TRY_AGAIN, photoPageName(0)))
    await button(BACK).click()
    await expect.element(tryAgain).toBeVisible()
    await button(CONTINUE).click()
    await expect.element(edited).toBeVisible()
    await button(BACK).click()
    await expect.element(tryAgain).toBeVisible()
    await button(BACK).click()
    await expect.element(pageNamed(PHOTOS)).toBeVisible()
    await expect.element(dialog().getByText(freeReadsText(3, 0), { exact: true })).toBeVisible()
    await button(CONTINUE).click()
    await expect.element(edited).toBeVisible()

    // Try Again asks first, and a no reads nothing.
    await button(BACK).click()
    await tryAgain.click()
    await page
      .getByRole('alertdialog', { name: DISCARD_IMPORT_TITLE })
      .getByRole('button', { name: CANCEL })
      .click()
    await queueSettled()
    expect(reads.sent).toHaveLength(2)

    // A yes gives the edits up only for new tunes: here one page fails and the other has none.
    await button(BACK).click()
    await choose(await photo('c.jpg'))
    await expect.element(pageImage(2)).toBeVisible()
    await expect.element(dialog().getByText(freeReadsText(3, 2), { exact: true })).toBeVisible()
    await button(CONTINUE).click()
    await importSheet.discardReview()
    await reads.answer(2, { kind: 'failed' })
    await reads.answer(3, found())
    await expect.element(dialog().getByText(NO_TUNES_ON_PAGE, { exact: true })).toBeVisible()
    await button(CONTINUE).click()
    await expect.element(edited).toBeVisible()

    // The failed page can be read again, and its tunes replace the review.
    await button(BACK).click()
    await tryAgain.click()
    await importSheet.discardReview()
    await reads.answer(4, found('Lost Girl'))
    await button(CONTINUE).click()
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    await expect.element(button(editTuneName('Sally Ann'))).toBeVisible()
    expect(reads.sent).toHaveLength(5)
  })

  it.each([
    ['Enter', '{Enter>5/}'],
    ['Space', '{ >5/}'],
  ])('%s held on Allow and Continue reads no page', async (_, held) => {
    const reads = heldReads()
    mountImport({ engine: reads.engine })
    await drop(await photo('a.jpg'))
    await expect.element(button(ALLOW_AND_CONTINUE)).toBeEnabled()
    ;(button(ALLOW_AND_CONTINUE).element() as HTMLElement).focus()
    await userEvent.keyboard(held)
    await expect.element(dialog().getByRole('group', { name: PHOTOS })).toHaveFocus()
    await expect.element(button(CONTINUE)).toBeEnabled()
    await queueSettled()
    expect(reads.sent).toEqual([])
  })

  it('Cancel stops the reads that still run', async () => {
    const reads = heldReads()
    const { onClosed } = mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await choose(await photo('a.jpg'), await photo('b.jpg'), await photo('c.jpg'))
    await button(CONTINUE).click()
    await expect.poll(() => reads.sent.length).toBe(2)
    await button(CANCEL).click()
    expect(reads.sent.some(({ signal }) => signal.aborted)).toBe(false)
    await importSheet.discardReview()
    await expect.poll(() => onClosed.mock.calls.length).toBe(1)
    expect(reads.sent.map(({ signal }) => signal.aborted)).toEqual([true, true])
    await reads.answer(0, { kind: 'failed' })
    await queueSettled()
    expect(reads.sent).toHaveLength(2)
  })

  it('names a photo that the browser cannot open and keeps the others', async () => {
    mountImport({ db: await dbThatAllows('photos'), engine: heldReads().engine })
    await source(CHOOSE_PHOTOS).click()
    const broken = new File(['not a photo'], 'IMG_1.heic', { type: 'image/heic' })
    await choose(broken, await photo('a.jpg'))
    await expect
      .element(dialog().getByRole('alert'))
      .toHaveTextContent(unreadableFilesMessage(['IMG_1.heic']))
    await expect.element(pageImage(0)).toBeVisible()
    await expect.element(button(CONTINUE)).toBeEnabled()
  })

  it('shows the line of a tune that is hard to read', async () => {
    const reads = heldReads()
    mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await choose(await photo('a.jpg'), await photo('b.jpg'))
    await button(CONTINUE).click()
    const position = { left: 0.1, top: 0.2, right: 0.9, bottom: 0.3 }
    await reads.answer(0, { kind: 'failed' })
    await reads.answer(1, {
      kind: 'ok',
      tunes: [tune('Elzics Farewll', { hard_to_read: true, position }), tune('Sally Ann')],
    })
    await button(CONTINUE).click()
    const edit = button(editTuneName('Elzics Farewll'))
    const line = dialog().getByRole('img', { name: LINE_AS_WRITTEN })
    await edit.click()
    await expect.element(line).toBeVisible()
    // The photo of the tune is still the same one after a page before it is removed.
    await button(DONE).click()
    await button(BACK).click()
    await button(BACK).click()
    await removeButton(0).click()
    await button(CONTINUE).click()
    await edit.click()
    await expect.element(line).toBeVisible()
  })

  it('a large screen keeps the page beside the tunes', async () => {
    await page.viewport(1280, 900)
    const reads = heldReads()
    mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(PHOTOS).click()
    await expect.element(button(TAKE_PHOTO)).not.toBeInTheDocument()
    await choose(await photo('a.jpg'), await photo('b.jpg'))
    await button(CONTINUE).click()
    await reads.answer(0, found('Lost Girl'))
    await reads.answer(1, found('Sally Ann'))
    await expect.element(pageNamed(REVIEW)).toBeVisible()
    await expect.element(pageImage(0)).toBeVisible()
    await button(NEXT_PAGE).click()
    await expect.element(pageImage(1)).toBeVisible()
  })
})

describe('a list in text that needs AI', () => {
  it('a text file asks and goes to AI as a pasted list does', async () => {
    const reads = heldReads()
    mountImport({ engine: reads.engine })
    await drop(new File([UNTIDY], 'tunes.txt'))
    await expect.element(question(READ_TEXT_QUESTION)).toBeVisible()
    expect(reads.sent).toEqual([])
    await button(ALLOW_AND_CONTINUE).click()
    await reads.answer(0, found('Lost Girl'))
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    expect(reads.sent.map(({ request }) => request)).toEqual([{ text: UNTIDY }])
  })

  it('a yes to photos does not cover text', async () => {
    const reads = heldReads(PREMIUM)
    mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await paste(UNTIDY)
    await expect.element(question(READ_TEXT_QUESTION)).toBeVisible()
    expect(reads.sent).toEqual([])
  })

  it.each([
    ['the free plan', FREE, true],
    ['Premium', PREMIUM, false],
  ])(
    'the free plan asks before each pasted list and Premium does not: %s',
    async (_, allowance, asks) => {
      const reads = heldReads(allowance)
      mountImport({ db: await dbThatAllows('text'), engine: reads.engine })
      await paste(UNTIDY)
      if (asks) await button(ALLOW_AND_CONTINUE).click()
      await reads.answer(0, found('Lost Girl'))
      await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
      expect(reads.sent[0]?.request).toEqual({ text: UNTIDY })
      // Another list, with the first one allowed.
      await button(BACK).click()
      await pasteField().fill(`${UNTIDY}, Forked Deer`)
      await button(CONTINUE).click()
      if (asks) await button(ALLOW_AND_CONTINUE).click()
      await expect.poll(() => reads.sent.length).toBe(2)
    },
  )

  it('Back during a read and then Continue sends the list once', async () => {
    const reads = heldReads({ ...FREE, limit: 1 })
    mountImport({ engine: reads.engine })
    await paste(UNTIDY)
    await button(ALLOW_AND_CONTINUE).click()
    await expect.poll(() => reads.sent.length).toBe(1)
    await button(BACK).click()
    await expect.element(pasteField()).toBeVisible()
    await button(CONTINUE).click()
    await reads.answer(0, found('Lost Girl'))
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    expect(reads.sent).toHaveLength(1)
  })

  it.each([
    ['a pasted list', PASTE, () => paste(UNTIDY)],
    ['a text file', FILE, () => drop(new File([UNTIDY], 'tunes.txt'))],
  ])('Not Now reads the list on the device: %s', async (_, sourceName, give) => {
    const reads = heldReads()
    mountImport({ engine: reads.engine })
    await give()
    await button(NOT_NOW).click()
    await expect.element(pageNamed(REVIEW)).toBeVisible()
    expect(reads.sent).toEqual([])
    // Back passes the page that only led on.
    await button(BACK).click()
    await expect.element(pageNamed(sourceName)).toBeVisible()
  })

  it.each<[string, AIReadOutcome]>([
    ['refused', { kind: 'failed' }],
    ['offline', { kind: 'offline' }],
    ['past its limit', { kind: 'limit', limit: 'free' }],
    ['off', { kind: 'unavailable' }],
    ['empty', found()],
  ])('a read that is %s goes on with the device', async (_, outcome) => {
    const reads = heldReads()
    mountImport({ engine: reads.engine })
    await paste(UNTIDY)
    await button(ALLOW_AND_CONTINUE).click()
    await expect.element(pageNamed(IMPORT_TUNES)).toBeVisible()
    await reads.answer(0, outcome)
    await expect.element(pageNamed(REVIEW)).toBeVisible()
    await expect.element(dialog().getByRole('checkbox').first()).toBeInTheDocument()
    expect(reads.sent).toHaveLength(1)
  })

  it.each<[string, ReadAllowance | null]>([
    ['no free read is left', { ...FREE, used: 3 }],
    ['the allowance is not known', null],
  ])('goes to the review with no question when %s', async (_, allowance) => {
    const reads = heldReads(allowance)
    mountImport({ engine: reads.engine })
    await paste(UNTIDY)
    await expect.element(pageNamed(REVIEW)).toBeVisible()
    expect(reads.sent).toEqual([])
  })
})
