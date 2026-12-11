import { describe, expect, it } from 'vitest'
import { heardLengthMs, PlayLog, type ReportedPlay, type PlayRecord } from './playLog'

function setup() {
  let t = 1_000_000
  const written: PlayRecord[] = []
  const ended: ReportedPlay[] = []
  const log = new PlayLog(
    () => t,
    (record) => written.push(record),
    (play) => ended.push(play),
  )
  const advance = (ms: number) => {
    t += ms
  }
  return { log, written, ended, advance, at: () => t }
}

describe('PlayLog', () => {
  it('writes nothing under ten seconds', () => {
    const { log, written, advance } = setup()
    log.start('rec-1', { context: 'row' }, 60_000)
    log.playing(true)
    advance(9_999)
    log.playing(false)
    log.end('closed')
    expect(written).toEqual([])
  })

  it('writes a play at ten seconds', () => {
    const { log, written, advance, at } = setup()
    const startedAt = at()
    log.start('rec-1', { context: 'row' }, 60_000)
    log.playing(true)
    advance(10_000)
    log.end('closed')
    expect(written).toEqual([
      {
        recordingId: 'rec-1',
        context: 'row',
        listId: null,
        tuneId: null,
        startedAt,
        listenedMs: 10_000,
        skipped: false,
        repeated: false,
      },
    ])
  })

  it('a play the queue skips is written at any length, once it started', () => {
    const { log, written, advance } = setup()
    log.start('rec-1', { context: 'list', listId: 'list-1' }, 60_000)
    log.playing(true)
    advance(2_000)
    log.start('rec-2', { context: 'list', listId: 'list-1' }, 60_000, { skipsPlayUnderWay: true })
    // Skipped before it ever played: nothing to write.
    log.start('rec-3', { context: 'list', listId: 'list-1' }, 60_000, { skipsPlayUnderWay: true })
    expect(written).toEqual([
      expect.objectContaining({ recordingId: 'rec-1', listenedMs: 2_000, skipped: true }),
    ])
  })

  it.each([
    { heardMs: 5_000, rows: [[12_000, false, true]] },
    {
      heardMs: 20_000,
      rows: [
        [20_000, false, false],
        [12_000, false, true],
      ],
    },
  ])(
    'a restart after $heardMs ms ends the play as a stop and marks the fresh play repeated',
    ({ heardMs, rows }) => {
      const { log, written, advance } = setup()
      log.start('rec-1', { context: 'list', listId: 'list-1' }, 60_000)
      log.playing(true)
      advance(heardMs)
      // A step back that finds nothing earlier to play restarts the item instead.
      log.replay({ context: 'list', listId: 'list-1' }, { restartsPrevious: true })
      log.playing(true)
      advance(12_000)
      log.end('closed')
      expect(written.map((r) => [r.listenedMs, r.skipped, r.repeated])).toEqual(rows)
    },
  )

  it('a tune page play keeps its tune', () => {
    const { log, written, advance } = setup()
    log.start('rec-1', { context: 'tune', tuneId: 'tune-1' }, 60_000)
    log.playing(true)
    advance(11_000)
    log.end('closed')
    expect(written).toEqual([
      expect.objectContaining({ context: 'tune', listId: null, tuneId: 'tune-1' }),
    ])
  })

  it('a short item played to the end counts', () => {
    const { log, written, advance } = setup()
    log.start('rec-1', { context: 'dock' }, 4_000)
    log.playing(true)
    advance(4_000)
    log.playing(false)
    log.end('closed')
    expect(written.map((r) => r.listenedMs)).toEqual([4_000])
  })

  it('pause and resume is one play', () => {
    const { log, written, advance, at } = setup()
    log.start('rec-1', { context: 'row' }, 60_000)
    advance(500)
    const startedAt = at()
    log.playing(true)
    advance(6_000)
    log.playing(false)
    // Paused time is not audible.
    advance(30_000)
    log.playing(true)
    advance(6_000)
    log.end('closed')
    expect(written).toEqual([expect.objectContaining({ startedAt, listenedMs: 12_000 })])
  })

  it('a new item ends the previous one', () => {
    const { log, written, advance } = setup()
    log.start('rec-1', { context: 'row' }, 60_000)
    log.playing(true)
    advance(15_000)
    log.start('rec-2', { context: 'row' }, 60_000)
    expect(written.map((r) => [r.recordingId, r.listenedMs])).toEqual([['rec-1', 15_000]])
    expect(log.current).toBe('rec-2')
    // The new item starts paused; only a fresh playing signal counts toward it.
    advance(20_000)
    log.end('closed')
    expect(written).toHaveLength(1)
  })

  it('context and list id are kept', () => {
    const { log, written, advance } = setup()
    log.start('rec-1', { context: 'list', listId: 'list-1' }, 60_000)
    log.playing(true)
    advance(11_000)
    log.end('closed')
    expect(written).toEqual([
      expect.objectContaining({ context: 'list', listId: 'list-1', listenedMs: 11_000 }),
    ])
  })

  it('an unknown length waits for ten seconds', () => {
    const { log, written, advance } = setup()
    log.start('rec-1', { context: 'row' })
    log.playing(true)
    advance(5_000)
    log.end('closed')
    expect(written).toEqual([])
  })

  it('takes the length the engine reports once loaded', () => {
    const { log, written, advance } = setup()
    log.start('rec-1', { context: 'row' })
    log.setLength(3_000)
    log.playing(true)
    advance(3_000)
    log.end('closed')
    expect(written.map((r) => r.listenedMs)).toEqual([3_000])
  })

  it('flush writes the open play and opens a fresh one for the same item', () => {
    const { log, written, advance, at } = setup()
    log.start('rec-1', { context: 'list', listId: 'list-1' }, 60_000)
    log.playing(true)
    advance(20_000)
    log.flush('finished')
    expect(written.map((r) => r.listenedMs)).toEqual([20_000])
    expect(log.current).toBe('rec-1')
    const resumedAt = at()
    log.playing(true)
    advance(12_000)
    log.end('closed')
    expect(written[1]).toEqual(
      expect.objectContaining({ context: 'list', listId: 'list-1', startedAt: resumedAt }),
    )
  })

  it('drop forgets the open play', () => {
    const { log, written, advance } = setup()
    log.start('rec-1', { context: 'row' }, 60_000)
    log.playing(true)
    advance(30_000)
    log.drop()
    log.end('closed')
    expect(written).toEqual([])
    expect(log.current).toBeNull()
  })
})

describe('PlayLog reports', () => {
  const ORIGIN = {
    context: 'list' as const,
    listId: 'list-1',
    report: { source: 'list' as const, queue: 'playlist' as const, trigger: 'chosen' as const },
  }

  it('PlayLog reports a 3-second play that it does not write', () => {
    const { log, written, ended, advance } = setup()
    log.start('rec-1', ORIGIN, 60_000)
    log.playing(true)
    advance(3_000)
    log.end('closed')
    expect(written).toEqual([])
    expect(ended).toEqual([
      {
        recordingId: 'rec-1',
        origin: ORIGIN,
        listenedMs: 3_000,
        lengthMs: 60_000,
        endedBy: 'closed',
        systemControlled: false,
      },
    ])
  })

  it('ended_by is skipped on item change, closed on close, finished at the end', () => {
    const { log, ended, advance } = setup()
    log.start('rec-1', ORIGIN, 60_000)
    log.playing(true)
    advance(1_000)
    log.start('rec-2', ORIGIN, 60_000)
    log.playing(true)
    advance(1_000)
    log.flush('finished')
    log.playing(true)
    advance(1_000)
    log.end('closed')
    expect(ended.map((play) => [play.recordingId, play.endedBy])).toEqual([
      ['rec-1', 'skipped'],
      ['rec-2', 'finished'],
      ['rec-2', 'closed'],
    ])
  })

  it('flush can reopen the item under a new origin', () => {
    const { log, ended, advance } = setup()
    log.start('rec-1', ORIGIN, 60_000)
    log.playing(true)
    advance(1_000)
    const advanced = { ...ORIGIN, report: { ...ORIGIN.report, trigger: 'auto_advance' as const } }
    log.flush('finished', advanced)
    log.playing(true)
    advance(1_000)
    log.end('closed')
    expect(ended.map((play) => play.origin.report?.trigger)).toEqual(['chosen', 'auto_advance'])
  })

  it('a system action marks only the open play', () => {
    const { log, ended, advance } = setup()
    log.start('rec-1', ORIGIN, 60_000)
    log.playing(true)
    advance(1_000)
    log.systemControlled()
    log.flush('finished')
    log.playing(true)
    advance(1_000)
    log.end('closed')
    expect(ended.map((play) => play.systemControlled)).toEqual([true, false])
  })

  it('reports nothing for a play that never sounded or was dropped', () => {
    const { log, ended, advance } = setup()
    log.start('rec-1', ORIGIN, 60_000)
    advance(5_000)
    log.start('rec-2', ORIGIN, 60_000)
    log.playing(true)
    advance(5_000)
    log.drop()
    log.end('closed')
    expect(ended).toEqual([])
  })
})

describe('heardLengthMs', () => {
  it('scales the length by the playback speed', () => {
    expect(heardLengthMs(6_000, 100)).toBe(6_000)
    expect(heardLengthMs(6_000, 150)).toBe(4_000)
    expect(heardLengthMs(6_000, 50)).toBe(12_000)
  })
})
