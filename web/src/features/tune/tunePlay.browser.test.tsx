import { page } from 'vitest/browser'
import { expect, it } from 'vitest'
import { embedFrame } from '../../test/embed'
import { openTestDb } from '../../test/db'
import { FakeAudioElement, fakePlaybackEngine } from '../../test/providers'
import { linkRow, recordingFile, recordingRow, tuneRow, userTuneRow } from '../../test/rows'
import { renderApp } from '../../test/renderApp'
import { PLAYER_REGION } from '../player/playerCopy'
import { PLAY, STOP } from '../player/transportCopy'
import { playName } from '../recordings/recordingNames'

const WIDE = { width: 1280, height: 800 }
const LABELS = { r1: 'First take', r2: 'Second take', r3: 'Third take' } as const
type RecordingId = keyof typeof LABELS

const LINK_TITLE = 'Apple take'

/**
 * A tune whose three recordings this device holds, in page order, and one Apple Music link.
 * `pinned` pins a recording to Play; `pinsLink` pins the link.
 */
async function mount({
  pinned,
  pinsLink = false,
}: { pinned?: RecordingId; pinsLink?: boolean } = {}) {
  const db = openTestDb()
  await db.tunes.put(tuneRow('t1', 'Old Joe Clark'))
  await db.user_tunes.put(
    userTuneRow('u-t1', 't1', {
      play_recording_id: pinned ?? null,
      play_link_id: pinsLink ? 'k1' : null,
    }),
  )
  await db.recording_links.put(
    linkRow('k1', 't1', {
      provider: 'apple_music',
      url: 'https://music.apple.com/us/album/x/1?i=2',
      title: LINK_TITLE,
    }),
  )
  for (const [index, id] of (Object.keys(LABELS) as RecordingId[]).entries()) {
    await db.recordings.put(
      recordingRow(id, {
        tune_id: 't1',
        label: LABELS[id],
        position: index,
        duration_ms: 3000,
        source_duration_ms: 3000,
      }),
    )
    await db.recording_files.put(
      recordingFile(id, {
        blob: new Blob(['x'], { type: 'audio/mp4' }),
        local_duration_ms: 3000,
      }),
    )
  }
  const element = new FakeAudioElement()
  const engine = fakePlaybackEngine(element as unknown as HTMLAudioElement)
  await renderApp({ path: '/catalog/t1', db, frame: WIDE, playbackEngine: engine })
  const endRecording = () => element.dispatchEvent(new Event('ended'))
  return { endRecording }
}

const sourceRow = (id: RecordingId) =>
  page.getByRole('grid').getByRole('row', { name: new RegExp(LABELS[id]) })

it('a source row on the tune page starts the tune queue at that source', async () => {
  const { endRecording } = await mount()
  await page.getByRole('button', { name: playName(LABELS.r2) }).click()
  await expect.element(sourceRow('r2')).toHaveAttribute('data-playing')
  endRecording()
  // Only a queue moves on, to the source after the one tapped.
  await expect.element(sourceRow('r3')).toHaveAttribute('data-playing')
})

const START_CASES: {
  name: string
  options: Parameters<typeof mount>[0]
  first: RecordingId | 'link'
  then?: RecordingId
}[] = [
  { name: 'the first source by default', options: {}, first: 'r1', then: 'r2' },
  { name: 'the pinned source', options: { pinned: 'r2' }, first: 'r2', then: 'r3' },
  { name: 'a pinned link', options: { pinsLink: true }, first: 'link' },
]

it.each(START_CASES)('the tune Play button starts at $name', async ({ options, first, then }) => {
  const { endRecording } = await mount(options)
  const rowOf = (id: RecordingId | 'link') =>
    id === 'link'
      ? page.getByRole('grid').getByRole('row', { name: new RegExp(LINK_TITLE) })
      : sourceRow(id)
  await page.getByRole('main').getByRole('button', { name: PLAY, exact: true }).click()
  await expect.element(rowOf(first)).toHaveAttribute('data-playing')
  // A link's embed reports no end, so only a recording moves the queue on by itself.
  if (!then) return
  endRecording()
  await expect.element(rowOf(then)).toHaveAttribute('data-playing')
})

it('marks only the playing source row', async () => {
  await mount()
  await page.getByRole('button', { name: playName(LABELS.r3) }).click()
  await expect.element(sourceRow('r3')).toHaveAttribute('data-playing')
  await expect.element(sourceRow('r1')).not.toHaveAttribute('data-playing')
})

it("shows Play on a stopped link's row and main button, and each plays it again", async () => {
  await mount({ pinsLink: true })
  const tunePage = page.getByRole('main')
  const linkSourceRow = page.getByRole('grid').getByRole('row', { name: new RegExp(LINK_TITLE) })
  const stop = () =>
    page
      .getByRole('region', { name: PLAYER_REGION })
      .getByRole('button', { name: STOP, exact: true })
      .click()
  // The link's embed loads again, as after the bar's Play.
  const playsAgain = () => expect.element(embedFrame()).toBeInTheDocument()
  await tunePage.getByRole('button', { name: PLAY, exact: true }).click()
  await expect.element(embedFrame()).toBeInTheDocument()

  await stop()
  await expect.element(embedFrame()).not.toBeInTheDocument()
  await tunePage.getByRole('button', { name: PLAY, exact: true }).click()
  await playsAgain()
  await expect.element(linkSourceRow).toHaveAttribute('data-playing')

  await stop()
  await expect.element(embedFrame()).not.toBeInTheDocument()
  // The row is named for what a press on it does.
  await page
    .getByRole('grid')
    .getByRole('row', { name: new RegExp(`^${PLAY} ${LINK_TITLE}`) })
    .click()
  await playsAgain()
})
