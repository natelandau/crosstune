import { expect } from 'vitest'
import type { PlayFirst } from '../../api/vocabulary'
import { describeSharedCases, loadSharedCases } from '../../test/sharedCases'
import { playlistSource } from './listSource'

interface Row {
  id: string
  tune_id: string
  deleted_at: string | null
  plays_now: boolean
}

interface Input {
  tune_id: string
  play_recording_id: string | null
  play_link_id: string | null
  play_first: PlayFirst
  recordings: Row[]
  links: (Row & { provider: string; full_song: boolean })[]
}

interface Expected {
  source: { kind: 'recording' | 'link'; id: string } | null
}

const cases = loadSharedCases<Input, Expected>(
  import.meta.glob('../../../../fixtures/list-source/*.json', { eager: true, import: 'default' }),
  'web',
)

describeSharedCases('list source shared cases', cases, 19, ({ input, expected }) => {
  const playsNow = new Set(
    [...input.recordings, ...input.links].filter((row) => row.plays_now).map((row) => row.id),
  )
  const source = playlistSource({
    tuneId: input.tune_id,
    pin: { recordingId: input.play_recording_id, linkId: input.play_link_id },
    // Ready on the server and online, so whether the plan plays it alone decides.
    recordings: input.recordings.map((row) => ({ ...row, state: 'ready' })),
    links: input.links.map((row) => ({ ...row, url: '', provider_ref: null })),
    playFirst: input.play_first,
    online: true,
    hasAudio: () => false,
    plays: (id) => playsNow.has(id),
    embeds: (link) => playsNow.has(link.id),
    playsFullSong: (link) => input.links.some((row) => row.id === link.id && row.full_song),
  })
  expect(source).toEqual(expected.source)
})
