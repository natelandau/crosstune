import Dexie from 'dexie'
import { page, userEvent } from 'vitest/browser'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import type { AIFoundTune, ReadAllowance, ReadRequest } from '../../../api/types'
import { setAIAllowed, setAllAIAllowed, settingsId } from '../../../commands/settings'
import { createTune } from '../../../commands/tunes'
import { getAITurnedOff } from '../../../db/meta'
import type { CrosstuneDb } from '../../../db/schema'
import { isAIAllowed, type AIReadKind } from '../../../db/types'
import type { AIReadOutcome, SyncEngine } from '../../../sync/types'
import { openTestDb } from '../../../test/db'
import { nextFrame } from '../../../test/gestures'
import { importSheet, mountImport, storedTitles } from '../../../test/importSheet'
import { testSession } from '../../../test/providers'
import { entitlementRow } from '../../../test/rows'
import { BACK, CANCEL, CONTINUE, DONE } from '../../../ui/confirmCopy'
import type { EventName } from '../../../usage/events'
import { recordingAnalytics } from '../../../usage/testing'
import { usePremiumSheet } from '../../plan/PremiumSheetProvider'
import { TRY_AGAIN } from '../../recordings/export/exportCopy'
import { unreadableFilesMessage } from '../../scans/scanCopy'
import { EDIT_TUNE_TITLE } from '../../tune/tuneFormCopy'
import {
  ADD_PAGE,
  ALLOW_AND_CONTINUE,
  CHOOSE_FILE,
  CHOOSE_PHOTOS,
  DAY_LIMIT_REACHED,
  DISCARD_IMPORT_TITLE,
  FILE,
  GET_PREMIUM,
  IMPORT_ANOTHER_LIST,
  IMPORT_OFFLINE,
  IMPORT_TUNES,
  LINE_AS_WRITTEN,
  NEXT_PAGE,
  NO_TUNES_IN_FILE,
  NO_TUNES_ON_PAGE,
  NOT_NOW,
  NOT_READ_BY_AI,
  PAGE_FAILED,
  PAGE_NO_CONNECTION,
  PASTE,
  PHOTOS,
  PLAYLIST_LINK,
  READING_LIST,
  READ_PHOTOS_QUESTION,
  READ_TEXT_QUESTION,
  REVIEW,
  TAKE_PHOTO,
  addTunesLabel,
  editTuneName,
  freePlanReadsText,
  freeReadsText,
  freeReadsUsedText,
  photoPageName,
  photosLeftOutText,
  readingPageText,
  removePageName,
  retryPageName,
} from '../importCopy'
import { aiAnswersFor } from './aiAnswers'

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

type Reads = ReturnType<typeof heldReads>

/** Ends once a read could have gone out after `held` ended, with frames to spare for its steps. */
async function timeToSend({ engine }: Reads, ...held: Promise<unknown>[]) {
  await Promise.all([...held, ...engine.readAllowance.mock.results.map(({ value }) => value)])
  for (let frame = 0; frame < 5; frame += 1) await nextFrame()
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

/** Presses the buttons of one question in one step, so nothing is stored or shown between. */
async function pressTogether(...labels: string[]) {
  await expect.element(button(ALLOW_AND_CONTINUE)).toBeEnabled()
  const buttons = labels.map((label) => button(label).element())
  for (const element of buttons) element.dispatchEvent(new MouseEvent('click', { bubbles: true }))
}
const allowThenNotNow = () => pressTogether(ALLOW_AND_CONTINUE, NOT_NOW)

/** Holds the first write of the settings until it is released. */
function holdFirstWrite(db: CrosstuneDb) {
  let release = () => {}
  const held = new Promise<void>((resolve) => (release = resolve))
  const put = db.user_settings.put.bind(db.user_settings)
  const spy = vi
    .spyOn(db.user_settings, 'put')
    .mockImplementationOnce((row) =>
      Dexie.Promise.resolve(Dexie.waitFor(held).then(() => put(row))),
    )
  const isHeld = () => expect.poll(() => spy.mock.calls.length).toBe(1)
  return { spy, isHeld, release }
}

/** Presses both, and lets the yes be stored but not the no that takes it back. */
async function allowThenNotNowUnsaved(db: CrosstuneDb) {
  const { spy, isHeld, release } = holdFirstWrite(db)
  spy.mockRejectedValueOnce(new Error(FULL_DISK))
  await button(ALLOW_AND_CONTINUE).click()
  await isHeld()
  await button(NOT_NOW).click()
  release()
  await expect.element(dialog().getByText(FULL_DISK)).toBeVisible()
}
const FULL_DISK = 'The disk is full.'

const mayRead = async (db: CrosstuneDb, kind: AIReadKind) =>
  isAIAllowed(await db.user_settings.get(settingsId(testSession.userId)), kind)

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

describe('what an import reports', () => {
  const NOTHING_FAILED: object[] = []
  function mountReporting(engine: Partial<SyncEngine>, db?: CrosstuneDb) {
    const analytics = recordingAnalytics()
    const mounted = mountImport({ engine, db, analytics })
    const sent = (name: EventName) =>
      analytics.sends().flatMap((send) => (send.name === name ? [send.props] : []))
    return { ...mounted, sent }
  }

  it('one failure for the pages of a read, and another for Try Again, up to the added tunes', async () => {
    const reads = heldReads({ ...FREE, limit: 9 })
    const { sent } = mountReporting(reads.engine)
    await source(CHOOSE_PHOTOS).click()
    await button(ALLOW_AND_CONTINUE).click()
    await choose(await photo('a.jpg'), await photo('b.jpg'), await photo('c.jpg'))
    await button(CONTINUE).click()
    await reads.answer(0, { kind: 'offline' })
    await reads.answer(1, { kind: 'offline' })
    await reads.answer(2, found('Lost Girl'))
    const tryAgain = button(retryPageName(TRY_AGAIN, photoPageName(0)))
    await expect.element(tryAgain).toBeVisible()
    const offline = { import_source: 'photo', reason: 'offline' }
    expect(sent('import_read_failed')).toEqual([offline])
    await tryAgain.click()
    await reads.answer(3, { kind: 'offline' })
    await expect.poll(() => sent('import_read_failed')).toEqual([offline, offline])

    await button(CONTINUE).click()
    await button(addTunesLabel(1)).click()
    const read = { import_source: 'photo', reader: 'ai', count_bucket: '1-9' }
    await expect
      .poll(() => sent('import_completed'))
      .toEqual([{ ...read, merged_bucket: '0', skipped_bucket: '0', list: 'none' }])
    expect(sent('import_reviewed')).toMatchObject([read])
    expect(sent('import_source_chosen')).toEqual([{ import_source: 'photo' }])
    expect(sent('ai_reading_answered')).toEqual([{ kind: 'photos', allowed: true }])
  })

  it('nothing for a page that fails after Back', async () => {
    const reads = heldReads()
    const { sent } = mountReporting(reads.engine, await dbThatAllows('photos'))
    await source(CHOOSE_PHOTOS).click()
    await choose(await photo('a.jpg'))
    await button(CONTINUE).click()
    await expect.poll(() => reads.sent.length).toBe(1)
    const asked = reads.engine.readAllowance.mock.calls.length
    await button(BACK).click()
    await reads.answer(0, { kind: 'failed' })
    // The end of the read asks for the allowance again.
    await expect.poll(() => reads.engine.readAllowance.mock.calls.length).toBe(asked + 1)
    expect(sent('import_read_failed')).toEqual(NOTHING_FAILED)
  })

  it.each<[string, AIReadOutcome | null, string, object[]]>([
    ['AI refused', { kind: 'unusable', isRefused: true }, UNTIDY, [{ reason: 'refused' }]],
    // The rules find no tune either, which is no second failure.
    ['nobody could read', { kind: 'failed' }, '~ '.repeat(50), [{ reason: 'other' }]],
    ['the person kept from AI', null, UNTIDY, NOTHING_FAILED],
    ['has no tunes and was kept from AI', null, '~ '.repeat(50), [{ reason: 'unreadable_file' }]],
  ])('a text file that %s, once at most', async (_, answer, text, failures) => {
    const reads = heldReads()
    const { sent } = mountReporting(reads.engine)
    await drop(new File([text], 'tunes.txt'))
    await button(answer ? ALLOW_AND_CONTINUE : NOT_NOW).click()
    if (answer) await reads.answer(0, answer)
    const shown = text === UNTIDY ? pageNamed(REVIEW) : dialog().getByRole('alert')
    await expect.element(shown).toBeVisible()
    expect(sent('import_read_failed')).toMatchObject(failures)
    expect(sent('import_read_failed')).toHaveLength(failures.length)
    expect(sent('ai_reading_answered')).toEqual([{ kind: 'text', allowed: answer !== null }])
  })

  it('one review for photos, also when they are reviewed again after another source', async () => {
    const reads = heldReads()
    const { sent } = mountReporting(reads.engine, await dbThatAllows('photos'))
    await source(CHOOSE_PHOTOS).click()
    await choose(await photo('a.jpg'))
    await button(CONTINUE).click()
    await reads.answer(0, found('Lost Girl'))
    await expect.element(button(addTunesLabel(1))).toBeEnabled()
    await button(BACK).click()
    await button(BACK).click()
    await paste('Sally Ann')
    await expect.element(button(addTunesLabel(1))).toBeEnabled()
    await button(BACK).click()
    await button(BACK).click()
    await source(CHOOSE_PHOTOS).click()
    await button(CONTINUE).click()
    await button(addTunesLabel(1)).click()
    await expect
      .poll(() => sent('import_completed'))
      .toMatchObject([{ import_source: 'photo', reader: 'ai' }])
    expect(sent('import_reviewed')).toMatchObject([
      { import_source: 'photo' },
      { import_source: 'paste' },
    ])
  })

  const timeOut = async (reads: Reads, index: number) => {
    await button(ALLOW_AND_CONTINUE).click()
    await reads.answer(index, { kind: 'failed', cause: 'timed_out' })
  }
  it.each<{
    name: string
    isOffline?: boolean
    first: (reads: Reads) => Promise<void>
    second: (reads: Reads) => Promise<void>
    readers: string[]
  }>([
    {
      name: 'the rules, offline and after Not Now',
      isOffline: true,
      first: async () => {},
      second: () => button(NOT_NOW).click(),
      readers: ['plain'],
    },
    {
      name: 'the rules, after AI was too slow twice',
      first: (reads) => timeOut(reads, 0),
      second: (reads) => timeOut(reads, 1),
      readers: ['plain'],
    },
    {
      name: 'the rules, then AI',
      first: () => button(NOT_NOW).click(),
      second: async (reads) => {
        await button(ALLOW_AND_CONTINUE).click()
        await reads.answer(0, found('Lost Girl'))
      },
      readers: ['plain', 'ai'],
    },
  ])('one review for each way that a list was read: $name', async (options) => {
    const online = vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(!options.isOffline)
    const reads = heldReads()
    const { sent } = mountReporting(reads.engine)
    await paste(UNTIDY)
    await options.first(reads)
    await expect.element(button(addTunesLabel(1))).toBeEnabled()
    online.mockReturnValue(true)
    window.dispatchEvent(new Event('online'))
    await button(BACK).click()
    await button(BACK).click()
    // Another source ends the review, so the list is read again.
    await source(PLAYLIST_LINK).click()
    await button(BACK).click()
    await importSheet.openPaste()
    await button(CONTINUE).click()
    await options.second(reads)
    await button(addTunesLabel(1)).click()
    await expect.poll(() => sent('import_completed')).toHaveLength(1)
    expect(sent('import_reviewed')).toMatchObject(options.readers.map((reader) => ({ reader })))
  })

  it.each([
    ['', false],
    [', and that the person left and came back to', true],
  ])('one failure for a list that AI refused, also when it is read again%s', async (_, isLeft) => {
    const reads = heldReads()
    const { sent } = mountReporting(reads.engine)
    await paste(UNTIDY)
    await button(ALLOW_AND_CONTINUE).click()
    if (isLeft) {
      await expect.poll(() => reads.sent).toHaveLength(1)
      await button(BACK).click()
      await button(CONTINUE).click()
      await expect.element(pageNamed(IMPORT_TUNES)).toBeVisible()
    }
    await reads.answer(0, { kind: 'unusable', isRefused: true })
    await expect.element(pageNamed(REVIEW)).toBeVisible()
    await button(BACK).click()
    await button(BACK).click()
    await source(PLAYLIST_LINK).click()
    await button(BACK).click()
    await importSheet.openPaste()
    await button(CONTINUE).click()
    await expect.element(pageNamed(REVIEW)).toBeVisible()
    expect(reads.sent).toHaveLength(1)
    expect(sent('import_read_failed')).toEqual([{ import_source: 'paste', reason: 'refused' }])
  })

  it.each([
    ['nothing for a photo that cannot be opened after Back', true],
    ['a photo that cannot be opened', false],
  ])('%s', async (_, isLeft) => {
    let failToOpen: (error: Error) => void = () => {}
    vi.spyOn(window, 'createImageBitmap').mockReturnValue(
      new Promise((_, reject) => (failToOpen = reject)),
    )
    const { sent } = mountReporting(heldReads().engine, await dbThatAllows('photos'))
    await source(CHOOSE_PHOTOS).click()
    await choose(new File(['x'], 'a.jpg', { type: 'image/jpeg' }))
    await expect.element(removeButton(0)).toBeVisible()
    if (isLeft) {
      await button(BACK).click()
      await expect.element(source(CHOOSE_PHOTOS)).toBeVisible()
    }
    failToOpen(new DOMException('', 'InvalidStateError'))
    await expect
      .element(dialog().getByRole('alert'))
      .toHaveTextContent(unreadableFilesMessage(['a.jpg']))
    const failure = { import_source: 'photo', reason: 'unreadable_file' }
    expect(sent('import_read_failed')).toEqual(isLeft ? NOTHING_FAILED : [failure])
  })

  it('photos dropped offline, and a file of another kind', async () => {
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
    const { sent } = mountReporting({})
    await drop(await photo('a.jpg'))
    await drop(new File(['x'], 'tunes.pdf'))
    expect(sent('import_read_failed')).toEqual([
      { import_source: 'photo', reason: 'offline' },
      { import_source: 'file', reason: 'unreadable_file' },
    ])
    expect(sent('import_source_chosen')).toEqual([])
  })

  it.each<[AIReadKind, () => Promise<void>, (reads: Reads) => Promise<void>, EventName[]]>([
    [
      'text',
      () => paste(UNTIDY),
      async (reads) => {
        await reads.answer(0, found('Forked Deer'))
        await expect.element(button(editTuneName('Forked Deer'))).toBeVisible()
        await expect.element(button(addTunesLabel(1))).toBeEnabled()
      },
      ['import_reviewed'],
    ],
    [
      'photos',
      () => source(CHOOSE_PHOTOS).click(),
      () => expect.element(button(CHOOSE_PHOTOS)).toBeVisible(),
      [],
    ],
  ])('Allow alone when it comes right after Not Now: %s', async (kind, ask, goOn, reviews) => {
    const reads = heldReads()
    const { sent } = mountReporting(reads.engine)
    await ask()
    await pressTogether(NOT_NOW, ALLOW_AND_CONTINUE)
    await goOn(reads)
    expect(sent('ai_reading_answered')).toEqual([{ kind, allowed: true }])
    expect(sent('import_reviewed')).toHaveLength(reviews.length)
  })

  it('a source once until another one is chosen, also from a drop and a pasted link', async () => {
    const { sent } = mountReporting({})
    const chosen = () => sent('import_source_chosen')
    await importSheet.openPaste()
    await button(BACK).click()
    await importSheet.paste('https://tidal.com/playlist/0f3a4f0e-6a52-4a34-9a59-2b3b0d0d9f11')
    await expect.element(pageNamed(PLAYLIST_LINK)).toBeVisible()
    await drop(new File(['Lost Girl'], 'tunes.txt'))
    await button(addTunesLabel(1)).click()
    await button(IMPORT_ANOTHER_LIST).click()
    await drop(new File(['Sally Ann'], 'tunes.txt'))
    await button(addTunesLabel(1)).click()
    await expect.element(button(IMPORT_ANOTHER_LIST)).toBeVisible()
    // A file that is dropped after the import begins a new one too.
    await drop(new File(['Forked Deer'], 'tunes.txt'))
    await expect.element(pageNamed(REVIEW)).toBeVisible()
    const sources = ['paste', 'playlist', 'file', 'file', 'file']
    expect(chosen()).toEqual(sources.map((import_source) => ({ import_source })))
  })
})

describe('the answers of other devices', () => {
  /** Goes to the last press before the kind is sent. */
  const READY: Record<AIReadKind, () => Promise<void>> = {
    text: async () => {
      await importSheet.openPaste()
      await pasteField().fill(UNTIDY)
    },
    photos: async () => {
      await source(CHOOSE_PHOTOS).click()
      await choose(await photo('a.jpg'))
      await expect.element(button(CONTINUE)).toBeEnabled()
    },
  }

  it.each<[string, AIReadKind, () => Promise<void>, () => Promise<void>, string]>([
    ['text', 'text', READY.text, () => button(CONTINUE).click(), READ_TEXT_QUESTION],
    ['photos', 'photos', READY.photos, () => button(CONTINUE).click(), READ_PHOTOS_QUESTION],
    [
      'the page for photos',
      'photos',
      async () => {},
      () => source(CHOOSE_PHOTOS).click(),
      READ_PHOTOS_QUESTION,
    ],
  ])('a no that is not here yet is fetched at the press: %s', async (_, kind, go, press, name) => {
    const reads = heldReads(PREMIUM)
    const db = await dbThatAllows(kind)
    let isOffElsewhere = false
    const sync = async () => {
      if (isOffElsewhere) await setAllAIAllowed(db, testSession.userId, false)
    }
    mountImport({ db, engine: { ...reads.engine, sync } })
    await expect.element(source(PASTE)).toBeVisible()
    await go()
    isOffElsewhere = true
    await press()
    await expect.element(question(name)).toBeVisible()
    expect(reads.sent).toEqual([])
  })

  it('fetches them as the import opens', async () => {
    const sync = vi.fn(async () => {})
    mountImport({ engine: { sync } })
    await expect.element(source(PASTE)).toBeVisible()
    expect(sync).toHaveBeenCalledTimes(1)
  })

  it('asks about a list when they cannot be fetched, and then takes the yes', async () => {
    const reads = heldReads(PREMIUM)
    const pullLatest = async () => false
    mountImport({ db: await dbThatAllows('text'), engine: { ...reads.engine, pullLatest } })
    await paste(UNTIDY)
    await expect.element(question(READ_TEXT_QUESTION)).toBeVisible()
    expect(reads.sent).toEqual([])
    await button(ALLOW_AND_CONTINUE).click()
    await reads.answer(0, { kind: 'failed' })
    await expect.element(pageNamed(REVIEW)).toBeVisible()
    expect(reads.sent).toHaveLength(1)
    await button(BACK).click()
    await button(CONTINUE).click()
    await reads.answer(1, found('Lost Girl'))
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
  })

  it('asks about photos when they cannot be fetched, also after Not Now, until a yes', async () => {
    const reads = heldReads(PREMIUM)
    const pullLatest = async () => false
    mountImport({ db: await dbThatAllows('photos'), engine: { ...reads.engine, pullLatest } })
    await source(CHOOSE_PHOTOS).click()
    await button(NOT_NOW).click()
    await source(CHOOSE_PHOTOS).click()
    await button(ALLOW_AND_CONTINUE).click()
    await choose(await photo('a.jpg'))
    await button(CONTINUE).click()
    await reads.answer(0, found('Lost Girl'))
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    expect(reads.sent).toHaveLength(1)
  })

  const goBack = () => button(BACK).click()
  const discard = async () => {
    await button(CANCEL).click()
    await importSheet.discardReview()
  }
  it.each<[string, AIReadKind, () => Promise<void>]>([
    ['Back from a list', 'text', goBack],
    ['Cancel of a list', 'text', discard],
    ['Back from photos', 'photos', goBack],
    ['Cancel of photos', 'photos', discard],
  ])('sends nothing after %s while they are fetched', async (_, kind, leave) => {
    const reads = heldReads(PREMIUM)
    const db = await dbThatAllows(kind)
    let end = () => {}
    const held = new Promise<boolean>((resolve) => (end = () => resolve(true)))
    const pullLatest = vi.fn(async () => true)
    mountImport({ db, engine: { ...reads.engine, pullLatest } })
    await READY[kind]()
    // Only the press of Continue waits, not the way to it.
    pullLatest.mockClear().mockReturnValueOnce(held)
    await button(CONTINUE).click()
    await expect.poll(() => pullLatest.mock.calls.length).toBe(1)
    const shown = kind === 'text' ? READING_LIST : readingPageText(1, 1)
    await expect.element(dialog().getByRole('group', { name: shown })).toBeVisible()
    await leave()
    end()
    await timeToSend(reads, held)
    expect(reads.sent).toEqual([])
    if (leave === goBack) await expect.element(button(CONTINUE)).toBeEnabled()
  })

  it.each<[string, AIReadKind, boolean]>([
    ['a list goes out after Keep', 'text', true],
    ['a list never goes out after Discard', 'text', false],
    ['a photo goes out after Keep', 'photos', true],
    ['a photo never goes out after Discard', 'photos', false],
  ])('fetched behind the question about closing, %s', async (_, kind, isKept) => {
    const reads = heldReads(PREMIUM)
    const db = await dbThatAllows(kind)
    let end = () => {}
    const held = new Promise<boolean>((resolve) => (end = () => resolve(true)))
    const pullLatest = vi.fn(async () => true)
    mountImport({ db, engine: { ...reads.engine, pullLatest } })
    await READY[kind]()
    pullLatest.mockClear().mockReturnValueOnce(held)
    await button(CONTINUE).click()
    await expect.poll(() => pullLatest.mock.calls.length).toBe(1)
    await button(CANCEL).click()
    const closing = page.getByRole('alertdialog', { name: DISCARD_IMPORT_TITLE })
    await expect.element(closing).toBeVisible()
    end()
    await timeToSend(reads, held)
    expect(reads.sent).toEqual([])
    if (isKept) {
      await userEvent.keyboard('{Escape}')
      await reads.answer(0, found('Lost Girl'))
      await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    } else {
      await importSheet.discardReview()
      await expect.element(closing).not.toBeInTheDocument()
      await timeToSend(reads)
      expect(reads.sent).toEqual([])
    }
  })

  it.each<[string, AIReadKind, string, () => Promise<void>]>([
    ['a list', 'text', READ_TEXT_QUESTION, async () => {}],
    [
      'the list with other spaces',
      'text',
      READ_TEXT_QUESTION,
      () => pasteField().fill(` ${UNTIDY.replace(' ', '  ')}`),
    ],
    ['a photo', 'photos', READ_PHOTOS_QUESTION, async () => {}],
  ])(
    'a read that waits for a busy server ends at a new press whose fetch fails: %s',
    async (_, kind, name, change) => {
      const reads = heldReads(PREMIUM)
      let isFetched = true
      const pullLatest = async () => isFetched
      mountImport({ db: await dbThatAllows(kind), engine: { ...reads.engine, pullLatest } })
      await READY[kind]()
      await button(CONTINUE).click()
      await reads.answer(0, { kind: 'wait', waitSeconds: 60 })
      await goBack()
      await change()
      isFetched = false
      const allowanceReads = reads.engine.readAllowance.mock.calls.length
      await button(CONTINUE).click()
      await expect.element(question(name)).toBeVisible()
      // The allowance is read again once the read that waited has ended.
      await expect
        .poll(() => reads.engine.readAllowance.mock.calls.length)
        .toBeGreaterThan(allowanceReads)
      expect(reads.sent).toHaveLength(1)
    },
  )

  it('a list that waits for a busy server goes out at a new press with no new question', async () => {
    const reads = heldReads({ ...FREE, limit: 1 })
    mountImport({ engine: reads.engine })
    await paste(UNTIDY)
    await button(ALLOW_AND_CONTINUE).click()
    await reads.answer(0, { kind: 'wait', waitSeconds: 60 })
    await goBack()
    await button(CONTINUE).click()
    await reads.answer(1, found('Lost Girl'))
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    expect(reads.sent).toHaveLength(2)
  })
})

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

  it.each([
    ['before any answer', false, () => button(NOT_NOW).click()],
    ['with AI turned off in Settings', true, () => button(NOT_NOW).click()],
    ['until a yes that stays', false, allowThenNotNow],
    ['until a yes that stays, with AI turned off', true, allowThenNotNow],
  ])('photos ask %s, and Not Now sends nothing', async (_, isTurnedOff, decline) => {
    const reads = heldReads()
    const db = openTestDb()
    if (isTurnedOff) await setAllAIAllowed(db, testSession.userId, false)
    const analytics = recordingAnalytics()
    mountImport({ db, engine: reads.engine, analytics })
    await source(CHOOSE_PHOTOS).click()
    await decline()
    await source(CHOOSE_PHOTOS).click()
    await expect.element(question(READ_PHOTOS_QUESTION)).toBeVisible()
    const row = await db.user_settings.get(settingsId(testSession.userId))
    expect(isAIAllowed(row, 'photos')).toBe(false)
    expect(await getAITurnedOff(db)).toBe(isTurnedOff)
    expect(reads.sent).toEqual([])
    const answers = analytics.sends().filter(({ name }) => name === 'ai_reading_answered')
    expect(answers).toMatchObject([{ props: { kind: 'photos', allowed: false } }])
  })

  it('the last Allow counts while the first one is still stored', async () => {
    const analytics = recordingAnalytics()
    const { db } = mountImport({ engine: heldReads().engine, analytics })
    const { isHeld, release } = holdFirstWrite(db)
    await source(CHOOSE_PHOTOS).click()
    await button(ALLOW_AND_CONTINUE).click()
    await isHeld()
    await button(NOT_NOW).click()
    await source(CHOOSE_PHOTOS).click()
    await expect.element(question(READ_PHOTOS_QUESTION)).toBeVisible()
    await button(ALLOW_AND_CONTINUE).click()
    release()
    await expect.element(button(CHOOSE_PHOTOS)).toBeVisible()
    const row = await db.user_settings.get(settingsId(testSession.userId))
    expect(isAIAllowed(row, 'photos')).toBe(true)
    const answers = analytics.sends().filter(({ name }) => name === 'ai_reading_answered')
    expect(answers).toMatchObject([{ props: { allowed: false } }, { props: { allowed: true } }])
  })

  it('a Not Now that was not saved is saved when an import opens again', async () => {
    const { db, unmount } = mountImport({ engine: heldReads().engine })
    await source(CHOOSE_PHOTOS).click()
    await allowThenNotNowUnsaved(db)
    expect(await mayRead(db, 'photos')).toBe(true)
    unmount()
    mountImport({ db, engine: heldReads().engine })
    await source(CHOOSE_PHOTOS).click()
    await expect.element(question(READ_PHOTOS_QUESTION)).toBeVisible()
    await expect.poll(() => mayRead(db, 'photos')).toBe(false)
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

  it('offers Premium once no more page fits', async () => {
    const open = vi.fn()
    vi.mocked(usePremiumSheet).mockReturnValue({ open, checkout: async () => {} })
    const reads = heldReads()
    const { onClosed } = mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await expect.element(dialog().getByText(/3 free AI reads left/)).toBeVisible()
    await choose(await photo('a.jpg'), await photo('b.jpg'), await photo('c.jpg'))
    await expect.element(button(ADD_PAGE)).toHaveAttribute('aria-disabled', 'true')
    await button(GET_PREMIUM).click()
    await importSheet.discardReview()
    // The import is gone before the plan opens, so its checkout never opens under a sheet.
    await expect.poll(() => open.mock.calls).toEqual([['ai_reads', 'view_plan']])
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
    await source(CHOOSE_PHOTOS).click()
    await expect.element(question(READ_PHOTOS_QUESTION)).toBeVisible()
    // The line with the number has no number until the allowance is known.
    await expect.element(dialog().getByText(freePlanReadsText(0))).not.toBeInTheDocument()
    const one = await photo('a.jpg')
    await drop(...Array.from({ length: n }, () => one))
    await button(ALLOW_AND_CONTINUE).click()
    await expect.element(button(ADD_PAGE)).toBeVisible()
    await expect.element(dialog().getByRole('alert')).toHaveTextContent(text)
  })

  it.each([
    ['one photo, by the free reads', FREE, 2, photosLeftOutText(1, { kind: 'free', left: 3 })],
    ['no photo, by the free reads', FREE, 3, photosLeftOutText(0, { kind: 'free', left: 3 })],
    ['no photo, by one import', PREMIUM, 20, photosLeftOutText(0, { kind: 'import', most: 20 })],
  ])('says that there was room for %s', async (_, allowance, chosen, text) => {
    mountImport({ db: await dbThatAllows('photos'), engine: heldReads(allowance).engine })
    await source(CHOOSE_PHOTOS).click()
    const one = await photo('a.jpg')
    await choose(...Array.from({ length: chosen }, () => one))
    await expect.element(removeButton(chosen - 1)).toBeVisible()
    await drop(one, one)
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

  it.each<[string, AIReadOutcome, string]>([
    ['on the server', { kind: 'failed' }, PAGE_FAILED],
    ['with no response', { kind: 'failed', hasNoResponse: true }, PAGE_NO_CONNECTION],
    ['while offline', { kind: 'offline' }, PAGE_NO_CONNECTION],
  ])('a page that fails %s can be read again, and the others stay', async (_, failure, text) => {
    const reads = heldReads()
    mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await choose(await photo('a.jpg'), await photo('b.jpg'))
    await button(CONTINUE).click()
    await reads.answer(0, failure)
    await reads.answer(1, found('Sally Ann'))
    await expect.element(dialog().getByText(text, { exact: true })).toBeVisible()
    await expect.element(button(CONTINUE)).toBeEnabled()
    await button(retryPageName(TRY_AGAIN, photoPageName(0))).click()
    await expect.poll(() => dialog().element().contains(document.activeElement)).toBe(true)
    await expect.poll(() => reads.sent.length).toBe(3)
    expect(reads.sent[2]?.request).toEqual(reads.sent[0]?.request)
    await reads.answer(2, found('Lost Girl'))
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    await expect.element(button(editTuneName('Sally Ann'))).toBeVisible()
  })

  it('a page that AI answered with nothing usable is sent again only by Try Again', async () => {
    const reads = heldReads({ ...FREE, limit: 9 })
    mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await choose(await photo('a.jpg', 50), await photo('b.jpg', 60))
    await button(CONTINUE).click()
    await reads.answer(0, { kind: 'unusable' })
    await reads.answer(1, found('Sally Ann'))
    const tryAgain = button(retryPageName(TRY_AGAIN, photoPageName(0)))
    await expect.element(tryAgain).toBeVisible()
    await button(BACK).click()
    await choose(await photo('c.jpg', 70))
    await button(CONTINUE).click()
    await reads.answer(2, found('Forked Deer'))
    await tryAgain.click()
    await reads.answer(3, found('Lost Girl'))
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    const widths = await Promise.all(reads.sent.map(({ request }) => widthOf(request)))
    expect(widths).toEqual([50, 60, 70, 50])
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

  it('a day limit stops the pages that wait, and each can be read again', async () => {
    const reads = heldReads(PREMIUM)
    mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    const names = ['a.jpg', 'b.jpg', 'c.jpg', 'd.jpg']
    await choose(...(await Promise.all(names.map((name) => photo(name)))))
    await button(CONTINUE).click()
    await reads.answer(0, { kind: 'limit', limit: 'day' })
    await reads.answer(1, { kind: 'limit', limit: 'day' })
    const limitText = dialog().getByText(DAY_LIMIT_REACHED)
    const tryAgain = (index: number) => button(retryPageName(TRY_AGAIN, photoPageName(index)))
    await expect.element(limitText).toBeVisible()
    await expect.element(tryAgain(3)).toBeVisible()

    // The pages stay in reach from the photos and from the sources, and none is sent on the way.
    await button(BACK).click()
    await expect.element(button(ADD_PAGE)).toHaveAttribute('aria-disabled', 'true')
    await button(BACK).click()
    await expect.element(limitText).toBeVisible()
    await source(CHOOSE_PHOTOS).click()
    await button(CONTINUE).click()
    await expect.element(tryAgain(3)).toBeVisible()
    expect(reads.sent).toHaveLength(2)

    // Each press sends one page, and a page that is read ends the limit.
    await tryAgain(3).click()
    await reads.answer(2, found('Lost Girl'))
    await expect.element(tryAgain(3)).not.toBeInTheDocument()
    await expect.element(tryAgain(0)).toBeVisible()
    await expect.element(limitText).not.toBeInTheDocument()
    expect(reads.sent).toHaveLength(3)
    await tryAgain(1).click()
    await reads.answer(3, found('Sally Ann'))
    await button(CONTINUE).click()
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    await expect.element(button(editTuneName('Sally Ann'))).toBeVisible()
    expect(reads.sent).toHaveLength(4)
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
    const tryAgain = button(retryPageName(TRY_AGAIN, photoPageName(2)))
    await expect.element(tryAgain).toBeVisible()
    expect(reads.sent.map(({ signal }) => signal.aborted)).toEqual([false, false])

    // The tunes that were read need no new yes, on any way to them.
    await button(CONTINUE).click()
    await importSheet.retitle('Sally Ann', 'Sally Ann (A)')
    await button(BACK).click()
    await button(BACK).click()
    await button(BACK).click()
    await source(CHOOSE_PHOTOS).click()
    await button(CONTINUE).click()
    await expect.element(question(READ_PHOTOS_QUESTION)).toBeVisible()
    await button(NOT_NOW).click()
    await expect.element(button(editTuneName('Sally Ann (A)'))).toBeVisible()
    expect(reads.sent).toHaveLength(2)

    // Only the page that was not sent is sent after a new yes.
    await button(BACK).click()
    await tryAgain.click()
    await button(ALLOW_AND_CONTINUE).click()
    await button(CONTINUE).click()
    await importSheet.discardReview()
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
    await reads.answer(0, found('Lost Girl'))
    await reads.answer(1, found('Sally Ann'))
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    await expect.element(button(editTuneName('Sally Ann'))).toBeVisible()
    expect(reads.sent.map(({ signal }) => signal.aborted)).toEqual([false, false])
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
    // One read is spent, and the allowance is read again only once the second page ends too.
    await expect.element(dialog().getByText(freeReadsText(2, 2), { exact: true })).toBeVisible()
    await expect.element(button(ADD_PAGE)).toHaveAttribute('aria-disabled', 'true')
    expect(reads.sent.map(({ signal }) => signal.aborted)).toEqual([false, false])
    // Only a page that was not sent can be removed.
    await expect.element(removeButton(2)).toBeVisible()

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
    await expect.element(tryAgain).toBeVisible()

    // A yes gives the edits up only for new tunes: here one page fails and the other has none.
    await button(BACK).click()
    await choose(await photo('c.jpg'))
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

  it('Import Another List still has the photo that was not read, and only that one', async () => {
    const reads = heldReads()
    const { db } = mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
    await source(CHOOSE_PHOTOS).click()
    await choose(await photo('a.jpg', 50), await photo('b.jpg', 70))
    await button(CONTINUE).click()
    await reads.answer(0, found('Lost Girl'))
    await reads.answer(1, { kind: 'failed' })
    await button(CONTINUE).click()
    await button(addTunesLabel(1)).click()
    await button(IMPORT_ANOTHER_LIST).click()
    await source(CHOOSE_PHOTOS).click()
    await expect.element(removeButton(0)).toBeVisible()
    await expect.element(pageImage(1)).not.toBeInTheDocument()
    await button(CONTINUE).click()
    await reads.answer(2, found('Sally Ann'))
    expect(await widthOf(reads.sent[2]!.request)).toBe(70)
    await button(addTunesLabel(1)).click()
    await expect.poll(() => storedTitles(db)).toEqual(['Lost Girl', 'Sally Ann'])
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
    // Another photo can be added only while the photos page is still there.
    await choose(await photo('b.jpg'))
    await expect.element(pageImage(1)).toBeVisible()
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
    // A stopped read sends nothing more.
    expect(reads.sent.map(({ signal }) => signal.aborted)).toEqual([true, true])
  })

  /** Drops the photos, and opens their page only once one of them could not be opened. */
  const dropBeforePage = async (files: File[], openPage: () => void) => {
    await drop(...files)
    await expect.element(dialog().getByRole('alert')).toBeVisible()
    openPage()
  }
  it.each<[string, (files: File[], openPage: () => void) => Promise<void>]>([
    [
      'chosen on the Photos page',
      async (files, openPage) => {
        await source(CHOOSE_PHOTOS).click()
        openPage()
        await choose(...files)
      },
    ],
    [
      'given on the File page',
      async (files, openPage) => {
        await source(CHOOSE_FILE).click()
        await expect.element(pageNamed(FILE)).toBeVisible()
        await dropBeforePage(files, openPage)
      },
    ],
    ['dropped on the first page', dropBeforePage],
  ])('names a photo that the browser cannot open and keeps the others: %s', async (_, give) => {
    let openPage = () => {}
    // The Photos page waits for the answers of other devices.
    const held = new Promise<boolean>((resolve) => (openPage = () => resolve(true)))
    const engine = { ...heldReads().engine, pullLatest: () => held }
    mountImport({ db: await dbThatAllows('photos'), engine })
    const broken = new File(['not a photo'], 'IMG_1.heic', { type: 'image/heic' })
    await give([broken, await photo('a.jpg')], openPage)
    await expect.element(pageNamed(PHOTOS)).toBeVisible()
    await expect
      .element(dialog().getByRole('alert'))
      .toHaveTextContent(unreadableFilesMessage(['IMG_1.heic']))
    await expect.element(pageImage(0)).toBeVisible()
    await expect.element(button(CONTINUE)).toBeEnabled()
  })

  describe('after a page that failed and a page with a tune that is hard to read', () => {
    beforeEach(async () => {
      const reads = heldReads()
      mountImport({ db: await dbThatAllows('photos'), engine: reads.engine })
      await source(CHOOSE_PHOTOS).click()
      await choose(await photo('a.jpg'), await photo('b.jpg'))
      await button(CONTINUE).click()
      const position = { left: 0.1, top: 0.2, right: 0.9, bottom: 0.3 }
      await reads.answer(0, { kind: 'failed' })
      await reads.answer(1, {
        kind: 'ok',
        tunes: [
          tune('Elzics Farewll', { hard_to_read: true, position }),
          tune('Sally Ann', { position }),
        ],
      })
      await button(CONTINUE).click()
      await expect.element(button(editTuneName('Elzics Farewll'))).toBeVisible()
    })

    const removeFailedPage = async () => {
      await button(BACK).click()
      await button(BACK).click()
      await removeButton(0).click()
    }
    it.each([
      ['', async () => {}],
      [
        ', also once the page before it is removed',
        async () => {
          await removeFailedPage()
          await button(CONTINUE).click()
        },
      ],
    ])('Edit Tune shows the line of every tune%s', async (_, change) => {
      await change()
      for (const title of ['Elzics Farewll', 'Sally Ann']) {
        await button(editTuneName(title)).click()
        await expect.element(pageNamed(EDIT_TUNE_TITLE)).toBeVisible()
        await expect.element(dialog().getByRole('img', { name: LINE_AS_WRITTEN })).toBeVisible()
        await button(DONE).click()
      }
    })

    it('the bar counts only the pages that are left', async () => {
      await removeFailedPage()
      await choose(await photo('c.jpg'))
      await button(CONTINUE).click()
      const bar = dialog().getByRole('progressbar', { name: readingPageText(2, 2) })
      await expect.element(bar).toHaveAttribute('aria-valuenow', '1')
    })
  })

  it.each([
    ['phone', 390, 844],
    ['large', 1280, 900],
  ])(
    'the review shows the line of a tune only when it is hard to read: %s',
    async (_, width, height) => {
      await page.viewport(width, height)
      const reads = heldReads()
      const db = await dbThatAllows('photos')
      // Two of the tunes share a name with the catalog, so the review asks about them.
      for (const title of ['Elzics Farewll', 'Sally Ann']) {
        await createTune(
          db,
          { title, composer_names: [] },
          { status: 'known', learned_from_names: [] },
        )
      }
      mountImport({ db, engine: reads.engine })
      await source(width < 768 ? CHOOSE_PHOTOS : PHOTOS).click()
      await choose(await photo('a.jpg'))
      await button(CONTINUE).click()
      const position = { left: 0.1, top: 0.2, right: 0.9, bottom: 0.3 }
      await reads.answer(0, {
        kind: 'ok',
        tunes: [
          tune('Elzics Farewll', { hard_to_read: true, position }),
          tune('Sally Ann', { position }),
          tune('Lost Girl', { position }),
        ],
      })
      await expect.element(pageNamed(REVIEW)).toBeVisible()
      await expect
        .poll(() => dialog().getByRole('img', { name: LINE_AS_WRITTEN }).elements().length)
        .toBe(1)
    },
  )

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

  it('a text file in which the rules find no tune asks, and says so only when AI finds none', async () => {
    const reads = heldReads()
    mountImport({ engine: reads.engine })
    // One long line with no letter and no number.
    const noTitles = '~ '.repeat(50)
    const refused = dialog().getByRole('alert')
    await drop(new File([noTitles], 'tunes.txt'))
    await expect.element(question(READ_TEXT_QUESTION)).toBeVisible()
    await button(NOT_NOW).click()
    await expect.element(refused).toHaveTextContent(NO_TUNES_IN_FILE)
    await expect.element(pageNamed(FILE)).toBeVisible()

    await drop(new File([noTitles], 'tunes.txt'))
    await button(ALLOW_AND_CONTINUE).click()
    await reads.answer(0, { kind: 'failed' })
    await expect.element(refused).toHaveTextContent(NO_TUNES_IN_FILE)

    await drop(new File([noTitles], 'tunes.txt'))
    await button(ALLOW_AND_CONTINUE).click()
    await reads.answer(1, found('Lost Girl'))
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
  })

  it('a text file that no reader can read says that it has no tunes', async () => {
    mountImport({ engine: heldReads({ ...FREE, used: 3 }).engine })
    await drop(new File(['~ '.repeat(50)], 'tunes.txt'))
    await expect.element(dialog().getByRole('alert')).toHaveTextContent(NO_TUNES_IN_FILE)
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
    await expect.element(dialog().getByText(NOT_READ_BY_AI)).not.toBeInTheDocument()
    expect(reads.sent).toEqual([])
    // Back passes the page that only led on.
    await button(BACK).click()
    await expect.element(pageNamed(sourceName)).toBeVisible()
    // The answer is for the list only, so photos ask their own question.
    await button(BACK).click()
    await source(CHOOSE_PHOTOS).click()
    await expect.element(question(READ_PHOTOS_QUESTION)).toBeVisible()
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

  it('the review says that AI did not read the list, until AI reads one', async () => {
    const reads = heldReads()
    mountImport({ engine: reads.engine })
    await paste(UNTIDY)
    await button(ALLOW_AND_CONTINUE).click()
    await reads.answer(0, { kind: 'failed' })
    const note = dialog().getByText(NOT_READ_BY_AI)
    await expect.element(note).toBeVisible()
    const review = dialog().getByRole('group', { name: REVIEW, exact: true })
    await expect.element(review).toHaveAccessibleDescription(NOT_READ_BY_AI)
    // Another page of the review does not end it.
    await importSheet.retitle(UNTIDY, 'Lost Girl')
    await expect.element(note).toBeVisible()

    await button(BACK).click()
    await pasteField().fill(`${UNTIDY}, Forked Deer`)
    await button(CONTINUE).click()
    await importSheet.discardReview()
    await button(ALLOW_AND_CONTINUE).click()
    await reads.answer(1, found('Forked Deer'))
    await expect.element(button(editTuneName('Forked Deer'))).toBeVisible()
    await expect.element(note).not.toBeInTheDocument()
  })

  const dropText = (text: string) => drop(new File([text], 'tunes.txt'))
  const pasteAgain = async (text: string) => {
    await button(BACK).click()
    await pasteField().fill(text)
    await button(CONTINUE).click()
  }
  const LISTS = [
    ['a pasted list', paste, pasteAgain],
    ['a text file', dropText, dropText],
  ] as const

  it.each(LISTS)('the same text goes to AI again after no answer: %s', async (_, give, again) => {
    const reads = heldReads()
    mountImport({ engine: reads.engine })
    await give(UNTIDY)
    await button(ALLOW_AND_CONTINUE).click()
    await reads.answer(0, { kind: 'failed' })
    await importSheet.retitle(UNTIDY, 'Lost Girl')
    const edited = button(editTuneName('Lost Girl'))
    const note = dialog().getByText(NOT_READ_BY_AI)

    // The edits stay until AI gives tunes.
    await again(UNTIDY)
    await importSheet.discardReview()
    await expect.element(question(READ_TEXT_QUESTION)).toBeVisible()
    expect(reads.sent).toHaveLength(1)
    await button(ALLOW_AND_CONTINUE).click()
    await reads.answer(1, { kind: 'offline' })
    await expect.element(edited).toBeVisible()
    await expect.element(note).toBeVisible()

    await again(UNTIDY)
    await importSheet.discardReview()
    await button(ALLOW_AND_CONTINUE).click()
    await reads.answer(2, found('Sally Ann'))
    await expect.element(button(editTuneName('Sally Ann'))).toBeVisible()
    await expect.element(edited).not.toBeInTheDocument()
    await expect.element(note).not.toBeInTheDocument()

    // The answer is kept, also for the text with other line ends.
    await importSheet.retitle('Sally Ann', 'Sally Ann (A)')
    await again(`${UNTIDY} \n\n`)
    await importSheet.retitle('Sally Ann (A)', 'Sally Ann (G)')
    await expect.element(button(editTuneName('Sally Ann (G)'))).toBeVisible()
    expect(reads.sent).toHaveLength(3)
  })

  it.each(LISTS)('Not Now ends the tries for the same text: %s', async (_, give, again) => {
    const reads = heldReads()
    mountImport({ engine: reads.engine })
    await give(UNTIDY)
    await button(ALLOW_AND_CONTINUE).click()
    await reads.answer(0, { kind: 'failed' })
    await expect.element(dialog().getByText(NOT_READ_BY_AI)).toBeVisible()
    await again(UNTIDY)
    await button(NOT_NOW).click()
    await importSheet.retitle(UNTIDY, 'Lost Girl')
    await expect.element(dialog().getByText(NOT_READ_BY_AI)).not.toBeInTheDocument()
    await again(UNTIDY)
    // Can be edited only when no question is open.
    await importSheet.retitle('Lost Girl', 'Lost Girl (A)')
    await expect.element(button(editTuneName('Lost Girl (A)'))).toBeVisible()
    expect(reads.sent).toHaveLength(1)
  })

  const pressNotNow = () => button(NOT_NOW).click()
  const OTHER_SPACES = ' Cluck Old  Hen, Sally Ann, Lost Girl'
  const FEWER_SPACES = 'Cluck Old Hen,Sally Ann,Lost Girl'
  it.each<
    [
      string,
      (text: string) => Promise<void>,
      (text: string) => Promise<void>,
      (db: CrosstuneDb) => Promise<void>,
      string,
    ]
  >([
    ['a pasted list', paste, pasteAgain, pressNotNow, UNTIDY],
    ['a text file', dropText, dropText, pressNotNow, UNTIDY],
    ['a list with other white space', paste, pasteAgain, pressNotNow, OTHER_SPACES],
    ['a list with less white space', paste, pasteAgain, pressNotNow, FEWER_SPACES],
    ['Not Now right after Allow', paste, pasteAgain, allowThenNotNow, UNTIDY],
    ['a Not Now that is not stored', paste, pasteAgain, allowThenNotNowUnsaved, UNTIDY],
  ])(
    'asks again for a list that got Not Now, also after a yes to another one: %s',
    async (_, give, again, decline, declined) => {
      const reads = heldReads(PREMIUM)
      const { db } = mountImport({ engine: reads.engine })
      const allowed = `${UNTIDY}, Forked Deer`
      const sentTexts = () => reads.sent.map(({ request }) => request.text)
      await give(UNTIDY)
      await decline(db)
      await expect.element(pageNamed(REVIEW)).toBeVisible()
      await again(allowed)
      await button(ALLOW_AND_CONTINUE).click()
      await reads.answer(0, found('Forked Deer'))
      await expect.element(button(editTuneName('Forked Deer'))).toBeVisible()

      await again(declined)
      await expect.element(question(READ_TEXT_QUESTION)).toBeVisible()
      expect(sentTexts()).toEqual([allowed])
      await button(ALLOW_AND_CONTINUE).click()
      await reads.answer(1, { kind: 'failed' })
      await expect.element(dialog().getByText(NOT_READ_BY_AI)).toBeVisible()
      expect(sentTexts()).toEqual([allowed, declined])

      // The yes to this list holds, so it is sent again with no question.
      await again(declined)
      await expect.poll(sentTexts).toEqual([allowed, declined, declined])
    },
  )

  it('Escape and Cancel do not give up a text file without asking', async () => {
    const reads = heldReads()
    mountImport({ engine: reads.engine })
    await dropText(UNTIDY)
    await expect.element(question(READ_TEXT_QUESTION)).toBeVisible()
    await userEvent.keyboard('{Escape}')
    await button(ALLOW_AND_CONTINUE).click()
    await expect.poll(() => reads.sent.length).toBe(1)
    await userEvent.keyboard('{Escape}')
    await button(CANCEL).click()
    await page
      .getByRole('alertdialog', { name: DISCARD_IMPORT_TITLE })
      .getByRole('button', { name: CANCEL })
      .click()
    await reads.answer(0, found('Lost Girl'))
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
  })

  it('takes no Cancel from a double click on Not Now', async () => {
    mountImport({ engine: heldReads().engine, axes: { density: 'touch' } })
    await dropText(UNTIDY)
    const notNow = button(NOT_NOW)
    await expect.element(notNow).toBeEnabled()
    // Near the edge that Cancel has too, beside the Back of the next page.
    const { width, height } = notNow.element().getBoundingClientRect()
    await notNow.dblClick({ position: { x: width - 4, y: height / 2 } })
    // The review can be edited only when no question is open.
    await importSheet.retitle(UNTIDY, 'Lost Girl')
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
  })

  it.each<[string, () => Promise<void>]>([
    [
      'chosen as another source',
      async () => {
        await button(BACK).click()
        await button(BACK).click()
        await source(CHOOSE_PHOTOS).click()
      },
    ],
    [
      'dropped on the pasted text',
      async () => {
        await button(BACK).click()
        await expect.element(pasteField()).toBeVisible()
        await drop(await photo('a.jpg'))
      },
    ],
    ['dropped on the review', async () => drop(await photo('a.jpg'))],
  ])('reads a list again after its edits were given up for photos %s', async (_, giveUp) => {
    mountImport({ engine: heldReads().engine })
    await paste('Lost Girl')
    await importSheet.retitle('Lost Girl', 'Edited')
    await expect.element(button(editTuneName('Edited'))).toBeVisible()
    await giveUp()
    await importSheet.discardReview()
    await button(NOT_NOW).click()
    await importSheet.openPaste()
    await button(CONTINUE).click()
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
  })

  it('sends nothing when the import is removed while Allow is saved', async () => {
    const reads = heldReads()
    const { db, unmount } = mountImport({ engine: reads.engine })
    const { isHeld, release } = holdFirstWrite(db)
    await paste(UNTIDY)
    await button(ALLOW_AND_CONTINUE).click()
    await isHeld()
    unmount()
    release()
    await expect.poll(() => mayRead(db, 'text')).toBe(true)
    await timeToSend(reads, aiAnswersFor(db).written())
    expect(reads.sent).toEqual([])
  })

  it('sends nothing once AI is turned off, also while an older Allow is saved', async () => {
    const reads = heldReads(PREMIUM)
    const db = await dbThatAllows('text')
    const answers = aiAnswersFor(db)
    let release = () => {}
    // Held outside the database, as a held transaction would hold the reads of the check too.
    const held = new Promise<void>((resolve) => (release = resolve))
    const read = async () => ({ isAllowed: false, isTurnedOff: false })
    answers.allow({ kind: 'photos' }, { read, storeYes: () => held })
    void answers.replaceAll(() => setAllAIAllowed(db, testSession.userId, false))
    mountImport({ db, engine: reads.engine })
    await paste(UNTIDY)
    await timeToSend(reads)
    expect(reads.sent).toEqual([])
    release()
    await expect.element(question(READ_TEXT_QUESTION)).toBeVisible()
    expect(reads.sent).toEqual([])
  })

  it('Not Now ends an earlier read of the list that waits for a busy server', async () => {
    const reads = heldReads()
    mountImport({ engine: reads.engine })
    await paste(UNTIDY)
    await button(ALLOW_AND_CONTINUE).click()
    await reads.answer(0, { kind: 'wait', waitSeconds: 60 })
    await pasteAgain(OTHER_SPACES)
    await button(NOT_NOW).click()
    await expect.element(pageNamed(REVIEW)).toBeVisible()
    await pasteAgain(UNTIDY)
    await button(ALLOW_AND_CONTINUE).click()
    await reads.answer(1, found('Forked Deer'))
    await expect.element(button(editTuneName('Forked Deer'))).toBeVisible()
    expect(reads.sent).toHaveLength(2)
  })

  it('a read that fails behind the question about edits is not sent again without asking', async () => {
    const reads = heldReads()
    mountImport({ engine: reads.engine })
    await paste(UNTIDY)
    await button(ALLOW_AND_CONTINUE).click()
    await reads.answer(0, { kind: 'failed' })
    await importSheet.retitle(UNTIDY, 'Lost Girl')
    await pasteAgain(UNTIDY)
    await importSheet.discardReview()
    await button(ALLOW_AND_CONTINUE).click()
    await expect.poll(() => reads.sent.length).toBe(2)
    // The read goes on, so Continue only waits for it.
    await button(BACK).click()
    await button(CONTINUE).click()
    await expect
      .element(page.getByRole('alertdialog', { name: DISCARD_IMPORT_TITLE }))
      .toBeVisible()
    await reads.answer(1, { kind: 'failed' })
    await importSheet.discardReview()
    await expect.element(question(READ_TEXT_QUESTION)).toBeVisible()
    expect(reads.sent).toHaveLength(2)
  })

  it('a list that changes after the question about edits is not sent as it was', async () => {
    const reads = heldReads(PREMIUM)
    const { readAllowance } = reads.engine
    const { db } = mountImport({ db: await dbThatAllows('text'), engine: reads.engine })
    await paste(UNTIDY)
    await reads.answer(0, { kind: 'failed' })
    await importSheet.retitle(UNTIDY, 'Lost Girl')
    await pasteAgain(UNTIDY)
    await expect
      .element(page.getByRole('alertdialog', { name: DISCARD_IMPORT_TITLE }))
      .toBeVisible()

    // The new plan asks for the allowance again, and Continue waits for its answer.
    let giveAllowance = (_: ReadAllowance) => {}
    const before = readAllowance.mock.calls.length
    readAllowance.mockReturnValueOnce(new Promise((resolve) => (giveAllowance = resolve)))
    await db.entitlements.put(entitlementRow({ premium_source: 'comp' }))
    await expect.poll(() => readAllowance.mock.calls.length).toBe(before + 1)
    await importSheet.discardReview()
    const changed = `${UNTIDY}, Forked Deer`
    await pasteField().fill(changed)
    giveAllowance(PREMIUM)
    await button(CONTINUE).click()
    await importSheet.discardReview()
    await expect
      .poll(() => reads.sent.map(({ request }) => request.text))
      .toEqual([UNTIDY, changed])
  })

  it('a text that was too long goes to AI once it fits', async () => {
    const reads = heldReads()
    mountImport({ engine: reads.engine })
    await paste(UNTIDY + ' '.repeat(50_000))
    await expect.element(dialog().getByText(NOT_READ_BY_AI)).toBeVisible()
    await pasteAgain(UNTIDY)
    await button(ALLOW_AND_CONTINUE).click()
    await expect.poll(() => reads.sent.map(({ request }) => request.text)).toEqual([UNTIDY])
  })

  const USED_UP = { ...FREE, used: 3 }
  it.each<[string, ReadAllowance[], boolean]>([
    ['at once', [PREMIUM], true],
    ['a moment later', [USED_UP, PREMIUM], true],
    ['not at all', [USED_UP, USED_UP, PREMIUM], false],
  ])('Premium during an import opens AI when the API knows it %s', async (_, answers, isOpen) => {
    const reads = heldReads(USED_UP)
    const { readAllowance } = reads.engine
    const { db } = mountImport({ engine: reads.engine })
    await paste(UNTIDY)
    await expect.element(dialog().getByText(NOT_READ_BY_AI)).toBeVisible()
    await button(BACK).click()
    await button(BACK).click()
    await expect.element(source(CHOOSE_PHOTOS)).toBeDisabled()

    const before = readAllowance.mock.calls.length
    for (const answer of answers) readAllowance.mockResolvedValueOnce(answer)
    await db.entitlements.put(entitlementRow({ premium_source: 'comp' }))
    await expect.poll(() => readAllowance.mock.calls.length).toBe(before + 1)
    await importSheet.openPaste()
    await button(CONTINUE).click()
    if (isOpen) {
      await expect.element(question(READ_TEXT_QUESTION)).toBeVisible()
      await button(NOT_NOW).click()
    }
    await expect.element(pageNamed(REVIEW)).toBeVisible()
    expect(readAllowance).toHaveBeenCalledTimes(before + Math.min(answers.length, 2))
    await button(BACK).click()
    await button(BACK).click()
    if (isOpen) await expect.element(source(CHOOSE_PHOTOS)).toBeEnabled()
    else await expect.element(source(CHOOSE_PHOTOS)).toBeDisabled()
    expect(reads.sent).toEqual([])
  })

  it('another text file asks before it replaces the edits, and a no returns to them', async () => {
    mountImport({ engine: heldReads().engine })
    await dropText(UNTIDY)
    await button(NOT_NOW).click()
    await importSheet.retitle(UNTIDY, 'Lost Girl')
    await dropText('Forked Deer')
    await page
      .getByRole('alertdialog', { name: DISCARD_IMPORT_TITLE })
      .getByRole('button', { name: CANCEL })
      .click()
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    await dropText('Forked Deer')
    await importSheet.discardReview()
    await expect.element(button(editTuneName('Forked Deer'))).toBeVisible()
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
