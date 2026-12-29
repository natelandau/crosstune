import { StrictMode } from 'react'
import { page, userEvent } from 'vitest/browser'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { recordingAnalytics } from '../../usage/testing'
import { activeItems, addToList, createList } from '../../commands/lists'
import { createTune } from '../../commands/tunes'
import { setNewTuneGenre, setNewTuneStatus } from '../../commands/settings'
import type { CrosstuneDb } from '../../db/schema'
import { reloadOnceFree } from '../../platform/pageReload'
import { openTestDb } from '../../test/db'
import { nextFrame } from '../../test/gestures'
import { pressBackdrop } from '../../test/pressPage'
import { dataProviders, testSession } from '../../test/providers'
import { renderWithProviders } from '../../test/render'
import { tuneRow, userTuneRow } from '../../test/rows'
import { workbookOf } from '../../test/workbookFile'
import { LIST_NAME_LABEL } from '../lists/listsCopy'
import { DISCARD } from '../capture/recordCopy'
import { TITLE_FIELD } from '../tune/tuneFormCopy'
import { BACK, CANCEL, CONTINUE, DONE } from '../../ui/confirmCopy'
import {
  CHOOSE_FILE,
  CHOOSE_FILE_BUTTON,
  CHOOSE_PHOTOS,
  COLUMNS,
  DISCARD_IMPORT_TITLE,
  FILE,
  GOOGLE_SHEETS,
  IMPORT_ANOTHER_LIST,
  IMPORT_LIST_LABEL,
  NEW_IMPORT_LIST,
  OVER_LIMIT_NOTE,
  PASTE,
  PASTE_LABEL,
  PLAYLIST_LINK,
  READER_NOT_LOADED,
  REVIEW,
  SET_FOR_ALL,
  SHORTENED_NOTE,
  TAKE_PHOTO,
  PASTE_TOO_LARGE,
  WHAT_CAN_I_PASTE,
  addTunesLabel,
  editTuneName,
  importListName,
  includeLabel,
  leftToChooseText,
  tunesAddedTitle,
  unknownFileKind,
} from './importCopy'
import { ImportSheet } from './ImportSheet'
import { openImportFile } from './openImportFile'
import { IMPORT_LIMIT } from './review/reviewModel'
import { ReaderLoadError } from './table/loadReader'
import { loadMarkdownReader } from './table/markdownTable'
import { loadWorkbookReader, openWorkbook } from './table/openWorkbook'

vi.mock('./openImportFile', { spy: true })
vi.mock('./table/markdownTable', { spy: true })
vi.mock('./table/openWorkbook', { spy: true })

beforeEach(() => page.viewport(390, 844))

const dialog = () => page.getByRole('dialog')
const pageNamed = (name: string) => page.getByRole('dialog', { name, exact: true })
const pasteField = () => dialog().getByRole('textbox', { name: PASTE_LABEL })
const row = (title: string) => button(editTuneName(title))
/** Changes a row's title on its own page. An empty title leaves the pasted text as its name. */
async function retitle(from: string, to: string) {
  await row(from).click()
  await dialog().getByRole('textbox', { name: TITLE_FIELD, exact: true }).fill(to)
  await button(DONE).click()
}
const include = (title: string) => dialog().getByRole('checkbox', { name: includeLabel(title) })
const button = (name: string) => dialog().getByRole('button', { name, exact: true })
// A source's row reads its title, then what it takes.
const source = (title: string) => dialog().getByRole('button', { name: new RegExp(`^${title} `) })
// A sheet on touch, an alert on pointer.
const discardQuestion = () =>
  page
    .getByRole('dialog', { name: DISCARD_IMPORT_TITLE })
    .or(page.getByRole('alertdialog', { name: DISCARD_IMPORT_TITLE }))
async function answerDiscard(answer: string) {
  await discardQuestion().getByRole('button', { name: answer }).click()
  await expect.element(discardQuestion()).not.toBeInTheDocument()
}
// The checkbox's input is visually hidden under its box, so a press lands on the row's label.
async function toggle(title: string) {
  await expect.element(include(title)).toBeInTheDocument()
  await page.elementLocator(include(title).element().closest('label')!).click()
}

async function mount({ density = 'pointer' as 'pointer' | 'touch', strict = false } = {}) {
  const db = openTestDb()
  return { db, ...render(db, density, strict) }
}

async function putTune(db: CrosstuneDb, index: number, title: string) {
  await db.tunes.put(tuneRow(`t${index}`, title))
  await db.user_tunes.put(userTuneRow(`u${index}`, `t${index}`))
}

function render(db: CrosstuneDb, density: 'pointer' | 'touch' = 'pointer', strict = false) {
  const analytics = recordingAnalytics()
  const onClosed = vi.fn()
  const Data = dataProviders({ db, analytics })
  const sheet = (open: boolean) => (
    <Data>
      <ImportSheet open={open} entry="settings" onClosed={onClosed} />
    </Data>
  )
  const opened = strict ? <StrictMode>{sheet(true)}</StrictMode> : sheet(true)
  const { rerender } = renderWithProviders(opened, { density })
  /** Takes the closed sheet away, as a screen does in `onClosed`. */
  const leave = () => rerender(sheet(false))
  /** Opens the sheet again after it closed. */
  const reopen = () => {
    leave()
    rerender(sheet(true))
  }
  return { analytics, onClosed, leave, reopen }
}

/** Drops a file whose bytes arrive only when the returned function is called. */
async function dropHeldFile(file = csvFile()): Promise<() => void> {
  const bytes = await file.arrayBuffer()
  let release = () => {}
  const held = new Promise<void>((resolve) => {
    release = resolve
  })
  const read = vi.spyOn(File.prototype, 'arrayBuffer').mockReturnValueOnce(held.then(() => bytes))
  await drop([file])
  await expect.poll(() => read.mock.calls.length).toBe(1)
  return release
}

/** Opens the paste page and fills it. */
async function paste(lines: string[]) {
  await source(PASTE).click()
  await pasteField().fill(lines.join('\n'))
}

/** Pastes the lines and continues to the review. */
async function review(lines: string[]) {
  await paste(lines)
  await button(CONTINUE).click()
  await expect.element(pageNamed(REVIEW)).toBeVisible()
}

/** Drops the files on the scrim, as a drag from the desktop that misses the sheet does. */
async function drop(files: File[]) {
  await expect.element(dialog()).toBeVisible()
  const dataTransfer = new DataTransfer()
  for (const file of files) dataTransfer.items.add(file)
  document
    .querySelector('[data-sheet-scrim]')!
    .dispatchEvent(new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer }))
}

/** Whether the browser would ask before it closes or reloads the page now. */
function asksBeforeLeaving(): boolean {
  const event = new Event('beforeunload', { cancelable: true })
  window.dispatchEvent(event)
  return event.defaultPrevented
}

const csvFile = (name = 'tunes.csv') => new File(['Tune,Key\nCluck Old Hen,A'], name)
const excelFile = (targets?: string[]) =>
  new File(
    [
      workbookOf({
        rows: '<row><c t="str"><v>Tune</v></c></row><row><c t="str"><v>Cluck Old Hen</v></c></row>',
        targets,
      }),
    ],
    'tunes.xlsx',
  )

async function titles(db: CrosstuneDb): Promise<string[]> {
  return (await db.tunes.toArray()).map((tune) => tune.title).toSorted()
}

const sent = (analytics: ReturnType<typeof recordingAnalytics>, name: string) =>
  analytics.sends().filter((send) => send.name === name)

describe('the sources', () => {
  it('offline disables the sources that need a connection', async () => {
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
    await mount()
    for (const title of [TAKE_PHOTO, CHOOSE_PHOTOS, GOOGLE_SHEETS, PLAYLIST_LINK]) {
      await expect.element(source(title)).toBeDisabled()
    }
    await expect.element(source(PASTE)).toBeEnabled()
    await expect.element(source(CHOOSE_FILE)).toBeEnabled()
  })

  it('keeps the pasted text when Back goes to the sources', async () => {
    await mount()
    await paste(['Cluck Old Hen'])
    await button(BACK).click()
    await source(PASTE).click()
    await expect.element(pasteField()).toHaveValue('Cluck Old Hen')
  })
})

it('replaces a null character in a pasted text', async () => {
  await mount()
  await paste(['Lost\0Girl'])
  await expect.element(pasteField()).toHaveValue('Lost\uFFFDGirl')
})

it('says that a pasted text holds too much, and reads it once it is shorter', async () => {
  await mount()
  await paste(['a'.repeat(50_001)])
  await button(CONTINUE).click()
  await expect.element(dialog().getByText(PASTE_TOO_LARGE)).toBeVisible()
  await pasteField().fill('Cluck Old Hen')
  await button(CONTINUE).click()
  await expect.element(button(addTunesLabel(1))).toBeVisible()
})

describe('files', () => {
  it.each([
    ['CSV file', csvFile],
    ['Excel file', () => excelFile()],
  ])('a dropped spreadsheet opens the columns page: %s', async (_, file) => {
    const { db } = await mount()
    await drop([file()])
    await expect.element(pageNamed(COLUMNS)).toBeVisible()
    await expect.element(dialog().getByText('Tune', { exact: true })).toBeVisible()
    await button(CONTINUE).click()
    await button(addTunesLabel(1)).click()
    await expect.poll(() => titles(db)).toEqual(['Cluck Old Hen'])
  })

  it('reads a chosen text file through to the catalog', async () => {
    const { db } = await mount()
    await source(CHOOSE_FILE).click()
    const bytes = new Uint8Array([0xff, 0xfe, ...[...'Fête'].flatMap((c) => [c.charCodeAt(0), 0])])
    await expect.poll(() => document.querySelector('input[type="file"]')).not.toBeNull()
    await userEvent.upload(
      document.querySelector<HTMLInputElement>('input[type="file"]')!,
      new File([bytes], 'TUNES.TXT', { type: '' }),
    )
    await button(addTunesLabel(1)).click()
    await expect.poll(() => titles(db)).toEqual(['Fête'])
  })

  it('refuses a kind it cannot read and stays where it was', async () => {
    const reason = unknownFileKind('pdf')
    await mount()
    await paste(['Cluck Old Hen'])
    await drop([new File(['%PDF'], 'tunes.pdf')])
    await expect.element(dialog().getByText(reason)).toBeVisible()
    await expect.element(pasteField()).toHaveValue('Cluck Old Hen')
    await button(CONTINUE).click()
    await expect.element(dialog().getByText(reason)).not.toBeInTheDocument()
  })

  it('announces the same refusal again when it happens again', async () => {
    await mount()
    const refuse = () => drop([new File(['%PDF'], 'tunes.pdf')])
    const alert = () => document.querySelector('[role=alert]')
    await refuse()
    await expect.element(dialog().getByRole('alert')).toHaveTextContent(unknownFileKind('pdf'))
    const first = alert()
    await refuse()
    // A screen reader reads an alert as it is added, not one that stays the same.
    await expect.poll(() => alert() !== null && alert() !== first).toBe(true)
    await expect.element(dialog().getByRole('alert')).toHaveTextContent(unknownFileKind('pdf'))
  })

  it('drops the message about a refused file once the tunes are added', async () => {
    await mount()
    await review(['Cluck Old Hen'])
    await drop([new File(['%PDF'], 'tunes.pdf')])
    await expect.element(dialog().getByRole('alert')).toBeVisible()
    await button(addTunesLabel(1)).click()
    await expect.element(dialog().getByRole('heading', { name: tunesAddedTitle(1) })).toBeVisible()
    await expect.element(dialog().getByRole('alert')).not.toBeInTheDocument()
  })

  it('keeps the message about a refused file when another file has been read', async () => {
    await mount()
    const release = await dropHeldFile()
    await drop([new File(['%PDF'], 'tunes.pdf')])
    await expect.element(dialog().getByText(unknownFileKind('pdf'))).toBeVisible()
    release()
    await expect.element(pageNamed(COLUMNS)).toBeVisible()
    await expect.element(dialog().getByText(unknownFileKind('pdf'))).toBeVisible()
    await button(CONTINUE).click()
    await expect.element(dialog().getByText(unknownFileKind('pdf'))).not.toBeInTheDocument()
  })

  it('loads the readers as it opens, and says nothing when that fails', async () => {
    const failure = new ReaderLoadError(new TypeError())
    vi.mocked(loadWorkbookReader).mockRejectedValueOnce(failure)
    vi.mocked(loadMarkdownReader).mockRejectedValueOnce(failure)
    await mount()
    await expect.poll(() => vi.mocked(loadWorkbookReader).mock.calls.length).toBe(1)
    await expect.poll(() => vi.mocked(loadMarkdownReader).mock.calls.length).toBe(1)
    expect(dialog().getByRole('alert').query()).toBeNull()
    await drop([excelFile()])
    await expect.element(pageNamed(COLUMNS)).toBeVisible()
  })

  it('a file reader that does not load leaves the import open', async () => {
    vi.mocked(openWorkbook).mockRejectedValueOnce(new ReaderLoadError(new TypeError()))
    await mount()
    await paste(['Cluck Old Hen'])
    await drop([excelFile()])
    await expect.element(dialog().getByText(READER_NOT_LOADED)).toBeVisible()
    await button(BACK).click()
    await source(PASTE).click()
    await expect.element(pasteField()).toHaveValue('Cluck Old Hen')
  })

  it('ignores a file that was still being read when the person went back', async () => {
    await mount()
    const release = await dropHeldFile(excelFile())
    await button(BACK).click()
    await source(PASTE).click()
    release()
    await pasteField().fill('Cluck Old Hen')
    await expect.element(button(CONTINUE)).toBeEnabled()
    await expect.element(pageNamed(PASTE)).toBeVisible()
    // Opening a large file would stop the page from answering.
    expect(openWorkbook).not.toHaveBeenCalled()
  })

  it('shows that a file is being read, until the person goes back', async () => {
    await mount()
    await dropHeldFile()
    await expect.element(button(CHOOSE_FILE_BUTTON)).toHaveAttribute('aria-busy', 'true')
    await button(BACK).click()
    await source(CHOOSE_FILE).click()
    await expect.element(button(CHOOSE_FILE_BUTTON)).toBeEnabled()
    await expect.element(button(CHOOSE_FILE_BUTTON)).not.toHaveAttribute('aria-busy')
  })

  it('a dropped file asks before it replaces an edited review', async () => {
    await mount({ density: 'touch' })
    await review(['Cluck Old Hen'])
    await retitle('Cluck Old Hen', 'Edited')
    await drop([csvFile()])
    await discardQuestion().getByRole('button', { name: CANCEL }).click()
    await expect.element(row('Edited')).toBeVisible()
    await expect.element(discardQuestion()).not.toBeInTheDocument()
    await drop([csvFile()])
    await discardQuestion().getByRole('button', { name: DISCARD }).click()
    await expect.element(pageNamed(COLUMNS)).toBeVisible()
  })
})

describe('closing', () => {
  it('opens a file that was read during the question once the person stays', async () => {
    await mount()
    await paste(['Cluck Old Hen'])
    const release = await dropHeldFile()
    await button(CANCEL).click()
    await expect.element(discardQuestion()).toBeVisible()
    release()
    await vi.mocked(openImportFile).mock.results.at(-1)?.value
    // The page would change with the next frame, if it did not wait.
    await nextFrame()
    await nextFrame()
    // The question hides the sheet behind it from the accessibility tree.
    const columnsPage = () => document.querySelector(`[role=group][aria-label=${COLUMNS}]`)
    expect(columnsPage()).toBeNull()
    await answerDiscard(CANCEL)
    await expect.element(pageNamed(COLUMNS)).toBeVisible()
  })

  it('opens again with nothing left over', async () => {
    const { onClosed, reopen } = await mount()
    await paste(['Cluck Old Hen'])
    const release = await dropHeldFile()
    await button(CANCEL).click()
    await discardQuestion().getByRole('button', { name: DISCARD }).click()
    await expect.poll(() => onClosed.mock.calls.length).toBe(1)
    reopen()
    await expect.element(source(PASTE)).toBeVisible()
    release()
    await source(PASTE).click()
    await expect.element(pasteField()).toHaveValue('')
    await expect.element(pageNamed(PASTE)).toBeVisible()
  })

  it('ignores a drop while the question is open', async () => {
    await mount()
    await paste(['Cluck Old Hen'])
    await button(CANCEL).click()
    await expect.element(discardQuestion()).toBeVisible()
    await drop([csvFile()])
    await answerDiscard(CANCEL)
    await expect.element(pasteField()).toHaveValue('Cluck Old Hen')
  })

  it('cancel asks once there is something to lose', async () => {
    const { db, onClosed } = await mount({ density: 'touch' })
    await paste(['Cluck Old Hen'])
    await button(CANCEL).click()
    await discardQuestion().getByRole('button', { name: CANCEL }).click()
    await expect.element(discardQuestion()).not.toBeInTheDocument()
    await expect.element(pasteField()).toHaveValue('Cluck Old Hen')
    expect(onClosed).not.toHaveBeenCalled()
    await button(CANCEL).click()
    await discardQuestion().getByRole('button', { name: DISCARD }).click()
    await expect.poll(() => onClosed.mock.calls.length).toBe(1)
    expect(await db.tunes.count()).toBe(0)
  })

  it.each([
    ['Done', 'a phone', 390, 844, () => button(DONE).click()],
    ['Done', 'a wide window', 1280, 900, () => button(DONE).click()],
    ['Escape', 'a phone', 390, 844, () => userEvent.keyboard('{Escape}')],
    ['Escape', 'a wide window', 1280, 900, () => userEvent.keyboard('{Escape}')],
    ['A click outside', 'a wide window', 1280, 900, pressBackdrop],
  ])('%s on the last page closes at once: %s', async (_, __, width, height, end) => {
    await page.viewport(width, height)
    const { db, onClosed } = await mount()
    await paste(['Red Haired Boy'])
    await button(BACK).click()
    await drop([csvFile()])
    if (width < 768) await button(CONTINUE).click()
    await button(addTunesLabel(1)).click()
    await expect.element(dialog().getByRole('group', { name: tunesAddedTitle(1) })).toHaveFocus()
    // The pasted text is still to import, and is given up with no question.
    await end()
    await expect.poll(() => onClosed.mock.calls.length).toBe(1)
    expect(await titles(db)).toEqual(['Cluck Old Hen'])
  })

  it('a reload for a new version waits until the import closes, then comes with no question', async () => {
    const asked = vi.fn()
    const { onClosed, leave } = await mount()
    await paste(['Cluck Old Hen'])
    reloadOnceFree(() => asked(asksBeforeLeaving()))
    await button(CANCEL).click()
    await discardQuestion().getByRole('button', { name: DISCARD }).click()
    await expect.poll(() => onClosed.mock.calls.length).toBe(1)
    // The Plan sheet can open in the step in which the screen takes the import away.
    expect(asked).not.toHaveBeenCalled()
    leave()
    await expect.poll(() => asked.mock.calls).toEqual([[false]])
  })

  it('leaving the page asks only while there is something to lose', async () => {
    await mount()
    await expect.element(source(PASTE)).toBeVisible()
    expect(asksBeforeLeaving()).toBe(false)
    await paste(['Cluck Old Hen'])
    await expect.poll(asksBeforeLeaving).toBe(true)
    await button(CONTINUE).click()
    await button(addTunesLabel(1)).click()
    await expect.element(button(DONE)).toBeVisible()
    await expect.poll(asksBeforeLeaving).toBe(false)
  })

  it('cancel closes at once with nothing to lose', async () => {
    const { onClosed } = await mount()
    await button(CANCEL).click()
    await expect.poll(() => onClosed.mock.calls.length).toBe(1)
  })
})

describe('the review', () => {
  it('adds the pasted tunes, says so, and closes', async () => {
    const { db, onClosed } = await mount()
    await review(["Soldier's Joy", 'Cluck Old Hen', 'Red Haired Boy'])
    await button(addTunesLabel(3)).click()
    await expect.element(dialog().getByText(tunesAddedTitle(3))).toBeVisible()
    // A screen reader reads the group's name as it takes the focus.
    await expect.element(dialog().getByRole('group', { name: tunesAddedTitle(3) })).toHaveFocus()
    expect(await db.tunes.count()).toBe(3)
    await button(DONE).click()
    await expect.poll(() => onClosed.mock.calls.length).toBe(1)
  })

  it('Import Another List starts again with nothing left over', async () => {
    const { db } = await mount()
    await review(['Cluck Old Hen'])
    await chooseList(NEW_IMPORT_LIST)
    await button(addTunesLabel(1)).click()
    await button(IMPORT_ANOTHER_LIST).click()
    await source(PASTE).click()
    await expect.element(pasteField()).toHaveValue('')
    await pasteField().fill('Red Haired Boy')
    await button(CONTINUE).click()
    await button(addTunesLabel(1)).click()
    await expect.poll(() => titles(db)).toEqual(['Cluck Old Hen', 'Red Haired Boy'])
    expect(await db.lists.count()).toBe(1)
  })

  it('keeps Continue disabled while the text is blank', async () => {
    await mount()
    await paste(['   ', ' '])
    await expect.element(button(CONTINUE)).toBeDisabled()
    await pasteField().fill('Cluck Old Hen')
    await expect.element(button(CONTINUE)).toBeEnabled()
  })

  it('Add waits until a checked row has a title or is unchecked', async () => {
    const { db } = await mount()
    await review(['Cluck Old Hen', 'Red Haired Boy'])
    await expect.element(button(addTunesLabel(2))).toBeEnabled()
    await retitle('Cluck Old Hen', '   ')
    await expect.element(dialog().getByText(leftToChooseText(1))).toBeVisible()
    await expect.element(button(addTunesLabel(1))).toBeDisabled()
    await retitle('Cluck Old Hen', 'Cluck Old Hen')
    await expect.element(button(addTunesLabel(2))).toBeEnabled()
    await retitle('Cluck Old Hen', '')
    await toggle('Cluck Old Hen')
    await button(addTunesLabel(1)).click()
    await expect.poll(() => titles(db)).toEqual(['Red Haired Boy'])
  })

  it.each([
    ['Done on a tune', editTuneName('Red Haired Boy'), false],
    ['Done on Set for All', SET_FOR_ALL, false],
    // The development build runs every effect twice.
    ['Done in development', SET_FOR_ALL, true],
  ])('%s goes back to the button that opened it', async (_, opener, strict) => {
    await mount({ strict })
    await review(['Cluck Old Hen', 'Red Haired Boy'])
    await button(opener).click()
    await expect.element(button(DONE)).toBeVisible()
    await button(DONE).click()
    await expect.element(button(opener)).toHaveFocus()
  })

  it('takes the status from the list, then from the setting, and the genre from the list only', async () => {
    const db = openTestDb()
    await setNewTuneStatus(db, testSession.userId, 'learning')
    await setNewTuneGenre(db, testSession.userId, 'Irish')
    render(db)
    await review(['# Known', 'Cluck Old Hen', '# Others', 'Red Haired Boy'])
    await button(addTunesLabel(2)).click()
    await expect.poll(() => db.user_tunes.count()).toBe(2)
    const stored = await Promise.all(
      (await db.user_tunes.toArray()).map(async ({ tune_id, status }) => {
        const tune = await db.tunes.get(tune_id)
        return [tune?.title, status, tune?.genre]
      }),
    )
    expect(stored.toSorted()).toEqual([
      ['Cluck Old Hen', 'known', null],
      ['Red Haired Boy', 'learning', null],
    ])
  })

  it('adds to a new list', async () => {
    const { db, analytics } = await mount()
    const pasted = ['Red Haired Boy', 'Cluck Old Hen', "Soldier's Joy"]
    await review(pasted)
    await chooseList(NEW_IMPORT_LIST, async () => {
      await expect
        .element(dialog().getByRole('textbox', { name: LIST_NAME_LABEL }))
        .toHaveValue(importListName(new Date()))
    })
    await button(addTunesLabel(3)).click()
    await expect.poll(() => sent(analytics, 'import_completed').length).toBe(1)
    const [list] = await db.lists.toArray()
    expect(await db.lists.count()).toBe(1)
    expect(list?.name).toBe(importListName(new Date()))
    expect(await listedTitles(db, list?.id ?? '')).toEqual(pasted)
    expect(sent(analytics, 'list_created')).toEqual([
      { name: 'list_created', props: { list_id: list?.id, count_bucket: '1-9' } },
    ])
    expect(sent(analytics, 'import_completed')[0]?.props).toMatchObject({ list: 'new' })
  })

  it('adds to an existing list after its items', async () => {
    const db = openTestDb()
    const listId = await createList(db, 'Tuesday jam')
    const { userTuneId } = await createTune(
      db,
      { composer_names: [], title: 'Old Joe Clark' },
      { learned_from_names: [], status: 'known' },
    )
    await addToList(db, listId, userTuneId)
    const { analytics } = render(db)
    await review(['Red Haired Boy', 'Cluck Old Hen'])
    await chooseList('Tuesday jam')
    await button(addTunesLabel(2)).click()
    await expect.poll(() => sent(analytics, 'import_completed').length).toBe(1)
    expect(await db.lists.count()).toBe(1)
    expect(await listedTitles(db, listId)).toEqual([
      'Old Joe Clark',
      'Red Haired Boy',
      'Cluck Old Hen',
    ])
    expect(sent(analytics, 'tunes_added_to_list')).toEqual([
      { name: 'tunes_added_to_list', props: { list_id: listId, count_bucket: '1-9' } },
    ])
    expect(sent(analytics, 'list_created')).toEqual([])
    expect(sent(analytics, 'import_completed')[0]?.props).toMatchObject({ list: 'existing' })
  })

  it('shows only the tunes up to the import limit', async () => {
    await mount()
    await review(Array.from({ length: IMPORT_LIMIT + 1 }, (_, index) => `Tune ${index + 1}`))
    await expect.element(dialog().getByText(OVER_LIMIT_NOTE)).toBeVisible()
    await expect.element(button(addTunesLabel(IMPORT_LIMIT))).toBeEnabled()
  })

  it('says that a title was shortened, with help, until it is edited', async () => {
    await mount()
    await review(['a'.repeat(205)])
    await expect.element(dialog().getByText(SHORTENED_NOTE)).toBeVisible()
    await expect.element(dialog().getByRole('link', { name: WHAT_CAN_I_PASTE })).toBeVisible()
    await retitle('a'.repeat(200), 'Short title')
    await expect.element(dialog().getByText(SHORTENED_NOTE)).not.toBeInTheDocument()
  })

  it('offers no help with pasting for a file', async () => {
    await mount()
    await drop([new File(['a'.repeat(205)], 'tunes.txt')])
    await expect.element(dialog().getByText(SHORTENED_NOTE)).toBeVisible()
    await expect
      .element(dialog().getByRole('link', { name: WHAT_CAN_I_PASTE }))
      .not.toBeInTheDocument()
  })

  it('sends the import events', async () => {
    const { analytics } = await mount()
    await review(['Cluck Old Hen', 'Red Haired Boy'])
    await toggle('Red Haired Boy')
    await button(addTunesLabel(1)).click()
    await expect.poll(() => sent(analytics, 'import_completed').length).toBe(1)
    const sends = analytics.sends()
    expect(sends).toEqual([
      { name: 'import_started', props: { entry: 'settings' } },
      { name: 'import_source_chosen', props: { import_source: 'paste' } },
      {
        name: 'import_reviewed',
        props: {
          import_source: 'paste',
          reader: 'plain',
          count_bucket: '1-9',
          duplicate_bucket: '0',
          has_warnings: false,
        },
      },
      {
        name: 'import_completed',
        props: {
          import_source: 'paste',
          reader: 'plain',
          count_bucket: '1-9',
          merged_bucket: '0',
          skipped_bucket: '1-9',
          list: 'none',
        },
      },
    ])
    const text = JSON.stringify(sends)
    expect(text).not.toContain('Cluck')
    expect(text).not.toContain('Red Haired')
  })

  it('takes no Add from a double click on Continue', async () => {
    // The touch sheet's header stays put as the page changes, so both clicks land on the button.
    const { db, analytics } = await mount({ density: 'touch' })
    await paste(['Cluck Old Hen', 'Red Haired Boy'])
    const box = button(CONTINUE).element().getBoundingClientRect()
    // Near the trailing edge, which the primary keeps as its label grows.
    await button(CONTINUE).dblClick({ position: { x: box.width - 4, y: box.height / 2 } })
    await expect.element(button(addTunesLabel(2))).toBeEnabled()
    expect(sent(analytics, 'import_completed')).toEqual([])
    expect(await db.tunes.count()).toBe(0)
    await button(addTunesLabel(2)).click()
    await expect.poll(() => db.tunes.count()).toBe(2)
  })

  it('moves focus into the review, so a second Enter on Continue adds nothing', async () => {
    const { db } = await mount()
    await paste(['Cluck Old Hen', 'Red Haired Boy'])
    await expect.element(button(CONTINUE)).toBeEnabled()
    ;(button(CONTINUE).element() as HTMLElement).focus()
    await userEvent.keyboard('{Enter}')
    await expect.element(dialog().getByRole('group', { name: REVIEW })).toHaveFocus()
    await expect.element(button(addTunesLabel(2))).toBeEnabled()
    await userEvent.keyboard('{Enter}')
    await expect.element(button(addTunesLabel(2))).toBeEnabled()
    expect(await db.tunes.count()).toBe(0)
  })

  it('keeps the review when Back then Continue leaves the text as it was', async () => {
    const { analytics } = await mount()
    await review(['Cluck Old Hen', 'Red Haired Boy'])
    await retitle('Cluck Old Hen', 'Cluck Old Hen (A)')
    await toggle('Red Haired Boy')
    await button(BACK).click()
    await button(CONTINUE).click()
    await expect.element(row('Cluck Old Hen (A)')).toBeVisible()
    await expect.element(include('Red Haired Boy')).not.toBeChecked()
    await expect.element(button(addTunesLabel(1))).toBeEnabled()
    expect(sent(analytics, 'import_reviewed')).toHaveLength(1)
  })

  it('asks before changed text replaces an edited review', async () => {
    await mount()
    await review(['Cluck Old Hen'])
    await retitle('Cluck Old Hen', 'Edited')
    await button(BACK).click()
    await pasteField().fill('Sally Goodin')
    await button(CONTINUE).click()
    await answerDiscard(CANCEL)
    await pasteField().fill('Cluck Old Hen')
    await button(CONTINUE).click()
    await expect.element(row('Edited')).toBeVisible()
    await button(BACK).click()
    await pasteField().fill('Sally Goodin')
    await button(CONTINUE).click()
    await answerDiscard(DISCARD)
    await expect.element(row('Sally Goodin')).toBeVisible()
  })

  it('a typed list name is work that a new file asks about', async () => {
    await mount()
    await review(['Cluck Old Hen'])
    await chooseList(NEW_IMPORT_LIST, () =>
      dialog().getByRole('textbox', { name: LIST_NAME_LABEL }).fill('Tuesday'),
    )
    await drop([csvFile()])
    await expect.element(discardQuestion()).toBeVisible()
  })

  it('asks before another tab replaces an edited review', async () => {
    await mount()
    const tab = (index: number) => button(`Tab ${index}`)
    await drop([excelFile(['tab.xml', 'tab.xml'])])
    await tab(0).click()
    await button(CONTINUE).click()
    await retitle('Cluck Old Hen', 'Edited')
    await button(BACK).click()
    await button(BACK).click()
    await tab(1).click()
    await answerDiscard(CANCEL)
    await tab(0).click()
    await button(CONTINUE).click()
    await expect.element(row('Edited')).toBeVisible()
  })

  /** Edits a review of a pasted list, then goes back to its text. */
  async function editPastedReview() {
    await review(['Cluck Old Hen'])
    await retitle('Cluck Old Hen', 'Edited')
    await button(BACK).click()
  }

  const replacements: [string, string, () => Promise<void>][] = [
    [
      'another source',
      FILE,
      async () => {
        await editPastedReview()
        await button(BACK).click()
        await source(CHOOSE_FILE).click()
      },
    ],
    [
      'changed text',
      REVIEW,
      async () => {
        await editPastedReview()
        await pasteField().fill('Sally Goodin')
        await button(CONTINUE).click()
      },
    ],
    [
      'another tab',
      COLUMNS,
      async () => {
        await drop([excelFile(['tab.xml', 'tab.xml'])])
        await button('Tab 0').click()
        await button(CONTINUE).click()
        await retitle('Cluck Old Hen', 'Edited')
        await button(BACK).click()
        await button(BACK).click()
        await button('Tab 1').click()
      },
    ],
  ]
  it.each(
    replacements.flatMap(([title, name, replace]) =>
      (['pointer', 'touch'] as const).map(
        (density) => [`${title}, ${density}`, name, replace, density] as const,
      ),
    ),
  )(
    'moves focus to the page after the question, so Enter adds nothing: %s',
    async (_, name, replace, density) => {
      const { db } = await mount({ density })
      await replace()
      await answerDiscard(DISCARD)
      await expect.element(dialog().getByRole('group', { name })).toHaveFocus()
      await userEvent.keyboard('{Enter}')
      await expect.element(pageNamed(name)).toBeVisible()
      expect(await db.tunes.count()).toBe(0)
    },
  )

  it('keeps a typed list when a dropped text file is imported', async () => {
    await mount()
    await paste(['Red Haired Boy'])
    await drop([new File(['Cluck Old Hen'], 'tunes.txt')])
    await button(addTunesLabel(1)).click()
    await button(IMPORT_ANOTHER_LIST).click()
    await source(PASTE).click()
    await expect.element(pasteField()).toHaveValue('Red Haired Boy')
  })

  it('asks about a tune that reached the catalog during the import', async () => {
    const { db } = await mount()
    await review(['Cluck Old Hen'])
    await expect.element(button(addTunesLabel(1))).toBeEnabled()
    await putTune(db, 0, 'Cluck Old Hen')
    await expect.element(dialog().getByText(leftToChooseText(1))).toBeVisible()
    await expect.element(include('Cluck Old Hen')).toBeChecked()
  })
})

async function listedTitles(db: CrosstuneDb, listId: string): Promise<(string | undefined)[]> {
  const items = (await activeItems(db, listId)).toSorted((a, b) => a.position - b.position)
  return Promise.all(
    items.map(async (item) => {
      const userTune = await db.user_tunes.get(item.user_tune_id)
      return (await db.tunes.get(userTune?.tune_id ?? ''))?.title
    }),
  )
}

/** Chooses the list for every tune. `check` runs before the page closes. */
async function chooseList(name: string, check?: () => Promise<void>) {
  await button(SET_FOR_ALL).click()
  await dialog()
    .getByRole('button', { name: new RegExp(IMPORT_LIST_LABEL) })
    .click()
  await page.getByRole('option', { name, exact: true }).click()
  await check?.()
  await button(DONE).click()
}
