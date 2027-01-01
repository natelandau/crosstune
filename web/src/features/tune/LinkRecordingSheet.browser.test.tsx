import { beforeEach, expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { createTune } from '../../commands/tunes'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { dataProviders, fakePlayer } from '../../test/providers'
import { renderWithProviders } from '../../test/render'
import { linkRow, recordingFile, recordingRow } from '../../test/rows'
import { DONE } from '../../ui/confirmCopy'
import { NOTHING_MATCHES } from '../catalog/catalogCopy'
import { RECORDINGS_ROW_ORIGIN } from '../player/playLog'
import { TuneQueueStartContext } from '../player/usePlaybackQueue'
import { PlayerContext } from '../player/usePlayer'
import { playName } from '../recordings/recordingNames'
import { SEARCH_RECORDINGS } from '../recordings/recordingsCopy'
import {
  LINK_RECORDING_TITLE,
  LINKED_TO_OTHER_TUNES,
  linkedToLine,
  linkRecordingName,
  MOVE,
  movedFromLine,
  moveToTuneTitle,
  NO_RECORDINGS_TO_LINK,
  NOT_LINKED,
  unlinkRecordingName,
} from './linkRecordingCopy'
import { LinkRecordingSheet } from './LinkRecordingSheet'

let db: CrosstuneDb
let forkedDeer: { id: string; title: string }
let sallyAnn: string

beforeEach(async () => {
  db = openTestDb()
  forkedDeer = {
    id: (
      await createTune(
        db,
        { composer_names: [], title: 'Forked Deer' },
        { learned_from_names: [], status: 'known' },
      )
    ).tuneId,
    title: 'Forked Deer',
  }
  sallyAnn = (
    await createTune(
      db,
      { composer_names: [], title: 'Sally Ann' },
      { learned_from_names: [], status: 'known' },
    )
  ).tuneId
  await db.recordings.put(recordingRow('mine', { label: 'Already here', tune_id: forkedDeer.id }))
  await db.recording_links.put(linkRow('video', forkedDeer.id, { title: 'Tune video' }))
})

async function seedOthers() {
  await db.recordings.bulkPut([
    recordingRow('loose', { label: 'Porch jam', added_at: '2026-01-03T12:00:00.000Z' }),
    recordingRow('sally', {
      label: 'Fiddlers convention',
      tune_id: sallyAnn,
      added_at: '2026-01-02T12:00:00.000Z',
    }),
  ])
  await db.recording_files.put(
    recordingFile('loose', { blob: new Blob(['x'], { type: 'audio/mp4' }) }),
  )
}

async function mount() {
  const player = fakePlayer()
  const startTuneQueue = vi.fn()
  const onClose = vi.fn()
  const Data = dataProviders({ db })
  renderWithProviders(
    <Data>
      <PlayerContext.Provider value={player}>
        {/* The tune page plays its own queue from a row; the picker's rows are not on it. */}
        <TuneQueueStartContext value={startTuneQueue}>
          <LinkRecordingSheet
            tune={forkedDeer}
            isOpen
            onClose={onClose}
            storage={null}
            localOnlyRows={undefined}
            report={async () => {}}
          />
        </TuneQueueStartContext>
      </PlayerContext.Provider>
    </Data>,
  )
  const dialog = page.getByRole('dialog', { name: LINK_RECORDING_TITLE })
  await expect.element(dialog).toBeVisible()
  return { dialog, player, startTuneQueue, onClose }
}

type Dialog = Awaited<ReturnType<typeof mount>>['dialog']

// A row's name is its action, then every line it shows; the titles here hold no regex syntax.
const openRow = (dialog: Dialog, title: string) =>
  dialog.getByRole('row', { name: new RegExp(`^${linkRecordingName(title)}(,|$)`) })
const addedRow = (dialog: Dialog, title: string) =>
  dialog.getByRole('row', {
    name: new RegExp(`^${unlinkRecordingName(`${title}(,.*)?`, forkedDeer.title)}$`),
  })

const tuneOf = async (id: string) => (await db.recordings.get(id))?.tune_id ?? null

it("shows two groups with headings and leaves out this tune's recordings and links", async () => {
  await seedOthers()
  const { dialog } = await mount()
  await expect.element(dialog.getByRole('heading', { name: NOT_LINKED })).toBeVisible()
  await expect.element(dialog.getByRole('heading', { name: LINKED_TO_OTHER_TUNES })).toBeVisible()
  await expect.element(openRow(dialog, 'Porch jam')).toBeVisible()
  await expect.element(openRow(dialog, 'Fiddlers convention')).toBeVisible()
  expect(dialog.getByText('Already here').elements()).toHaveLength(0)
  expect(dialog.getByText('Tune video').elements()).toHaveLength(0)
})

it('a press on the row adds it, the plus becomes a check, the search keeps focus, and a second press undoes it', async () => {
  await seedOthers()
  const { dialog } = await mount()
  await openRow(dialog, 'Porch jam').getByText('Porch jam', { exact: true }).click()
  await expect.poll(() => tuneOf('loose')).toBe(forkedDeer.id)
  await expect.element(addedRow(dialog, 'Porch jam')).toBeVisible()
  await expect.element(dialog.getByRole('searchbox', { name: SEARCH_RECORDINGS })).toHaveFocus()

  await addedRow(dialog, 'Porch jam').getByText('Porch jam', { exact: true }).click()
  await expect.poll(() => tuneOf('loose')).toBeNull()
  await expect.element(openRow(dialog, 'Porch jam')).toBeVisible()
})

it('the play button plays without adding', async () => {
  await seedOthers()
  const { dialog, player, startTuneQueue } = await mount()
  await dialog.getByRole('button', { name: playName('Porch jam') }).click()
  expect(player.play).toHaveBeenCalledWith(
    { kind: 'recording', id: 'loose' },
    { origin: RECORDINGS_ROW_ORIGIN },
  )
  expect(startTuneQueue).not.toHaveBeenCalled()
  await expect.element(openRow(dialog, 'Porch jam')).toBeVisible()
  expect(await tuneOf('loose')).toBeNull()
})

it('a row on another tune shows its Linked to line and asks before moving', async () => {
  await seedOthers()
  const { dialog } = await mount()
  const row = openRow(dialog, 'Fiddlers convention')
  await expect.element(row.getByText(linkedToLine('Sally Ann'))).toBeVisible()
  await row.getByText('Fiddlers convention', { exact: true }).click()
  await expect
    .element(page.getByRole('alertdialog', { name: moveToTuneTitle(forkedDeer.title) }))
    .toBeVisible()
  expect(await tuneOf('sally')).toBe(sallyAnn)
  await page.getByRole('button', { name: MOVE }).click()
  await expect.poll(() => tuneOf('sally')).toBe(forkedDeer.id)
  await expect
    .element(addedRow(dialog, 'Fiddlers convention').getByText(movedFromLine('Sally Ann')))
    .toBeVisible()
  // The question takes focus while it asks, and gives it back to the search for the next pick.
  await expect.element(dialog.getByRole('searchbox', { name: SEARCH_RECORDINGS })).toHaveFocus()
})

it('Enter on a lone match on another tune asks, and Enter again moves it', async () => {
  await seedOthers()
  const { dialog } = await mount()
  await expect.element(openRow(dialog, 'Fiddlers convention')).toBeVisible()
  await dialog.getByRole('searchbox', { name: SEARCH_RECORDINGS }).fill('convention')
  await expect.element(openRow(dialog, 'Porch jam')).not.toBeInTheDocument()
  await userEvent.keyboard('{Enter}')
  await expect
    .element(page.getByRole('alertdialog', { name: moveToTuneTitle(forkedDeer.title) }))
    .toBeVisible()
  await userEvent.keyboard('{Enter}')
  await expect.poll(() => tuneOf('sally')).toBe(forkedDeer.id)
})

it('shows the empty text when nothing is left to link', async () => {
  const { dialog } = await mount()
  await expect.element(dialog.getByText(NO_RECORDINGS_TO_LINK)).toBeVisible()
  expect(dialog.getByRole('heading', { name: NOT_LINKED }).elements()).toHaveLength(0)
})

it('shows Nothing matches for a search with no match', async () => {
  await seedOthers()
  const { dialog } = await mount()
  await expect.element(openRow(dialog, 'Porch jam')).toBeVisible()
  await dialog.getByRole('searchbox', { name: SEARCH_RECORDINGS }).fill('Soldier')
  await expect.element(dialog.getByText(NOTHING_MATCHES)).toBeVisible()
  expect(dialog.getByText(NO_RECORDINGS_TO_LINK).elements()).toHaveLength(0)
})

it('Done closes', async () => {
  await seedOthers()
  const { dialog, onClose } = await mount()
  await dialog.getByRole('button', { name: DONE }).click()
  expect(onClose).toHaveBeenCalledOnce()
})

it('keeps a row that the arrow keys scroll back to clear of the pinned search', async () => {
  await db.recordings.bulkPut(
    Array.from({ length: 40 }, (_, at) =>
      recordingRow(`many-${at}`, {
        label: `Session ${at}`,
        added_at: new Date(Date.UTC(2026, 0, 1, 0, 40 - at)).toISOString(),
      }),
    ),
  )
  const { dialog } = await mount()
  const search = dialog.getByRole('searchbox', { name: SEARCH_RECORDINGS }).element()
  const pinnedBottom = () => search.closest('.sticky')!.getBoundingClientRect().bottom
  const first = openRow(dialog, 'Session 0')
  await expect.element(first).toBeInTheDocument()
  ;(first.element() as HTMLElement).focus()
  for (let at = 0; at < 39; at++) await userEvent.keyboard('{ArrowDown}')
  for (let at = 0; at < 38; at++) {
    await userEvent.keyboard('{ArrowUp}')
    await new Promise((settled) => requestAnimationFrame(() => requestAnimationFrame(settled)))
    const row = document.activeElement!.closest('[role="row"]')!
    expect(row.getBoundingClientRect().top).toBeGreaterThanOrEqual(pinnedBottom() - 1)
  }
})
