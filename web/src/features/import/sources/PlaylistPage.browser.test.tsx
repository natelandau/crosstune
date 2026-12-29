import { page, userEvent } from 'vitest/browser'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import type { PlaylistOutcome, SyncEngine } from '../../../sync/types'
import { importSheet, mountImport, storedTitles } from '../../../test/importSheet'
import { playlistPart } from '../../../test/playlist'
import { BACK, CONTINUE } from '../../../ui/confirmCopy'
import { TRY_AGAIN } from '../../recordings/export/exportCopy'
import {
  addTunesLabel,
  continueWithTunesLabel,
  IMPORT_ANOTHER_LIST,
  NOT_A_PLAYLIST_LINK,
  PLAYLIST_OVER_LIMIT_NOTE,
  PHOTOS_AND_PLAYLISTS_UNAVAILABLE,
  PLAYLIST_LINK,
  PLAYLIST_NOT_OPEN,
  PLAYLIST_PARTLY_READ,
  PLAYLISTS_UNAVAILABLE,
  READING_PLAYLIST,
  REVIEW,
  PLAYLIST_FAILED,
  SERVICE_TOO_SLOW,
  SPOTIFY_COMING_SOON,
  tracksFromText,
} from '../importCopy'
import { IMPORT_LIMIT } from '../review/reviewModel'

const { button, dialog, pageNamed, retitle } = importSheet
const LINK = 'https://tidal.com/playlist/0f3a4f0e-6a52-4a34-9a59-2b3b0d0d9f11'
const OTHER_LINK = 'https://tidal.com/playlist/1f3a4f0e-6a52-4a34-9a59-2b3b0d0d9f11'

const field = () => dialog().getByRole('textbox', { name: PLAYLIST_LINK })
const openPage = () =>
  dialog()
    .getByRole('button', { name: new RegExp(`^${PLAYLIST_LINK} `) })
    .click()

beforeEach(() => page.viewport(390, 844))

/** An engine that gives these answers in turn. */
function answering(...answers: PlaylistOutcome[]) {
  const readPlaylist = vi.fn<SyncEngine['readPlaylist']>(async () => answers.shift()!)
  return { engine: { readPlaylist }, readPlaylist }
}

/** Opens the page and reads the link. */
async function read(link = LINK) {
  await openPage()
  await field().fill(link)
  await button(CONTINUE).click()
}

it('reads a playlist with Return, through to the catalog', async () => {
  const { engine } = answering(
    playlistPart(['Lost Girl (Live)'], 'p2', 'Jam'),
    playlistPart(['Sally Ann'], null),
  )
  const { db } = mountImport({ engine })
  await openPage()
  await field().fill(` ${LINK} `)
  await userEvent.keyboard('{Enter}')
  await expect.element(dialog().getByText(tracksFromText(2, 'tidal'))).toBeVisible()
  await button(addTunesLabel(2)).click()
  await expect.poll(() => storedTitles(db)).toEqual(['Lost Girl', 'Sally Ann'])
  // The link is done with, so the next import starts without it.
  await button(IMPORT_ANOTHER_LIST).click()
  await openPage()
  await expect.element(field()).toHaveValue('')
})

it('a Spotify link says coming soon', async () => {
  mountImport()
  await openPage()
  await field().fill('https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M')
  await expect.element(dialog().getByText(SPOTIFY_COMING_SOON)).toBeVisible()
  await expect.element(button(CONTINUE)).toBeDisabled()
  await field().fill(LINK)
  await expect.element(dialog().getByText(SPOTIFY_COMING_SOON)).not.toBeInTheDocument()
  await expect.element(button(CONTINUE)).toBeEnabled()
})

it.each<[string, string, PlaylistOutcome, string]>([
  [
    'a link to one track',
    'https://tidal.com/track/1',
    playlistPart(['Lost Girl'], null),
    NOT_A_PLAYLIST_LINK,
  ],
  ['a private playlist', LINK, { kind: 'not_found' }, PLAYLIST_NOT_OPEN],
  ['a service that is too slow', LINK, { kind: 'too_slow' }, SERVICE_TOO_SLOW],
  ['a service that fails', LINK, { kind: 'failed' }, PLAYLIST_FAILED],
])('stays on the page and says why: %s', async (_, link, answer, reason) => {
  const { engine } = answering(answer)
  mountImport({ engine })
  await read(link)
  await expect.element(dialog().getByRole('alert')).toHaveTextContent(reason)
  await expect.element(field()).toHaveValue(link)
  await field().fill(OTHER_LINK)
  await expect.element(dialog().getByRole('alert')).not.toBeInTheDocument()
})

it.each([
  ['only playlists are', 20, PLAYLISTS_UNAVAILABLE],
  ['photos and playlists are', 0, PHOTOS_AND_PLAYLISTS_UNAVAILABLE],
])('names what is off when %s', async (_, limit, reason) => {
  const { engine } = answering({ kind: 'unavailable' })
  const readAllowance = async () => ({
    used: 0,
    limit,
    photo_pages_this_month: 0,
    photo_pages_per_month: null,
    month_resets_on: null,
  })
  mountImport({ engine: { ...engine, readAllowance } })
  await read()
  // The whole text, as one of the two can end with the other's words.
  await expect.element(dialog().getByText(reason, { exact: true })).toBeVisible()
})

it('says that a playlist holds more than one import can', async () => {
  const titles = Array.from({ length: IMPORT_LIMIT }, (_, index) => `Tune ${index}`)
  const { engine } = answering(playlistPart(titles, 'more'))
  mountImport({ engine })
  await read()
  await expect.element(pageNamed(REVIEW)).toBeVisible()
  await expect.element(dialog().getByText(PLAYLIST_OVER_LIMIT_NOTE)).toBeVisible()
})

describe('a read that stops in the middle', () => {
  const stopped = [playlistPart(['Lost Girl'], 'p2', 'Jam'), { kind: 'failed' }] as const
  const partNote = () => dialog().getByText(PLAYLIST_PARTLY_READ)

  it('goes on from there with Try Again', async () => {
    const { engine, readPlaylist } = answering(...stopped, playlistPart(['Sally Ann'], null))
    mountImport({ engine })
    await read()
    await expect.element(partNote()).toBeVisible()
    await button(TRY_AGAIN).click()
    await expect.element(button(addTunesLabel(2))).toBeVisible()
    expect(readPlaylist.mock.calls.map(([, position]) => position)).toEqual([null, 'p2', 'p2'])
  })

  it('gives the part to the review only when the person takes it', async () => {
    const { engine } = answering(...stopped, playlistPart(['Lost Girl', 'Sally Ann'], null))
    mountImport({ engine })
    await read()
    await button(continueWithTunesLabel(1)).click()
    await expect.element(button(addTunesLabel(1))).toBeVisible()
    // Continue reads the playlist again, as the review holds only a part of it.
    await button(BACK).click()
    await button(CONTINUE).click()
    await expect.element(button(addTunesLabel(2))).toBeVisible()
  })
})

it('Back ends the read and ignores what comes later', async () => {
  let answer = (_: PlaylistOutcome) => {}
  const signals: AbortSignal[] = []
  const readPlaylist: SyncEngine['readPlaylist'] = (_url, _position, signal) => {
    signals.push(signal)
    return new Promise((resolve) => {
      answer = resolve
    })
  }
  mountImport({ engine: { readPlaylist } })
  await read()
  await expect.element(dialog().getByText(READING_PLAYLIST)).toBeVisible()
  await expect.element(dialog().getByRole('group', { name: READING_PLAYLIST })).toHaveFocus()
  await expect.poll(() => signals.length).toBe(1)
  await button(BACK).click()
  await expect.element(field()).toHaveValue(LINK)
  expect(signals[0]?.aborted).toBe(true)
  answer(playlistPart(['Lost Girl'], null))
  await field().fill(OTHER_LINK)
  await expect.element(pageNamed(PLAYLIST_LINK)).toBeVisible()
})

it('returns to an edited review of the same link, and asks before it reads another', async () => {
  const { engine, readPlaylist } = answering(playlistPart(['Lost Girl'], null))
  // A pointer, as the question is an alert there.
  mountImport({ engine, axes: { density: 'pointer' } })
  await read()
  await retitle('Lost Girl', 'Lost Boy')
  await button(BACK).click()
  await button(CONTINUE).click()
  await expect.element(dialog().getByText('Lost Boy')).toBeVisible()
  await button(BACK).click()
  await field().fill(OTHER_LINK)
  await button(CONTINUE).click()
  await expect.element(page.getByRole('alertdialog')).toBeVisible()
  expect(readPlaylist).toHaveBeenCalledTimes(1)
})
