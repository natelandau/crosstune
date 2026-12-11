import { expect } from 'vitest'
import { describeSharedCases, loadSharedCases } from '../../test/sharedCases'
import { decidePlayRow, type EndedPlay } from './playLog'

type Expected =
  | { written: false }
  | {
      written: true
      listenedMs: number
      timed: boolean
      skipped: boolean
      repeated: boolean
      openedExternally: boolean
      service: EndedPlay['service']
    }

const cases = loadSharedCases<{ play: EndedPlay }, Expected>(
  import.meta.glob('../../../../fixtures/play-history/*.json', { eager: true, import: 'default' }),
  'web',
)

describeSharedCases('play history shared cases', cases, 14, ({ input, expected }) => {
  const row = decidePlayRow(input.play)
  if (!expected.written) {
    expect(row).toBeNull()
    return
  }
  expect(row).toEqual({
    listened_ms: expected.listenedMs,
    timed: expected.timed,
    skipped: expected.skipped,
    repeated: expected.repeated,
    opened_externally: expected.openedExternally,
    service: expected.service,
  })
})
