import { expect } from 'vitest'
import { describeSharedCases, loadSharedCases } from '../test/sharedCases'
import { playingRecordings, type CountedRecording } from './playingRecordings'

const cases = loadSharedCases<
  { limit: number | null; recordings: CountedRecording[] },
  { playing: string[]; counted: number; room: number | null; unread_plays: boolean }
>(
  import.meta.glob('../../../fixtures/playing-recordings/*.json', {
    eager: true,
    import: 'default',
  }),
  'web',
)

describeSharedCases('playing recordings shared cases', cases, 9, ({ input, expected }) => {
  const playing = playingRecordings(input.recordings, input.limit)
  const ids = input.recordings.map((recording) => recording.id).filter(playing.plays)
  expect(ids.sort()).toEqual([...expected.playing].sort())
  // A recording that is neither playing nor deleted waits for the plan.
  const held = input.recordings.filter((row) => !row.deleted_at && !ids.includes(row.id))
  expect(input.recordings.filter((row) => playing.holdsBack(row.id))).toEqual(held)
  expect(playing.holdsBack('unread')).toBe(!expected.unread_plays)
  expect(playing.counted).toBe(expected.counted)
  expect(playing.room).toBe(expected.room)
  expect(playing.plays('unread')).toBe(expected.unread_plays)
  expect(playing.limit).toBe(input.limit)
})
