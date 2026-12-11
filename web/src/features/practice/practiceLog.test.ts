import { describe, expect, it } from 'vitest'
import { PracticeLog, type ClosedVisit, type PracticeRecord } from './practiceLog'
import type { IsolateEffect } from '../../api/vocabulary'

function setup() {
  let t = 2_000_000
  const written: PracticeRecord[] = []
  const closed: ClosedVisit[] = []
  const log = new PracticeLog(
    () => t,
    (record) => written.push(record),
    (visit) => closed.push(visit),
  )
  const advance = (ms: number) => {
    t += ms
  }
  return { log, written, closed, advance, at: () => t }
}

const DEFAULTS = { speedPercent: 100, pitchCents: 0, isolate: null }

describe('PracticeLog', () => {
  it('a loop session is practice', () => {
    const { log, written, advance, at } = setup()
    log.open('rec-1', DEFAULTS)
    advance(1_000)
    const startedAt = at()
    log.playing(true)
    log.usedLoop('loop-1')
    advance(8_000)
    log.usedLoop('loop-2')
    log.usedLoop('loop-1')
    advance(4_000)
    log.playing(false)
    expect(log.close()).toBe('practice')
    expect(written).toEqual([
      {
        recordingId: 'rec-1',
        startedAt,
        durationMs: 12_000,
        loopIds: ['loop-1', 'loop-2'],
        speedPercent: 100,
        pitchCents: 0,
        isolate: null,
      },
    ])
  })

  it('a slowed down session is practice', () => {
    const { log, written, advance } = setup()
    log.open('rec-1', DEFAULTS)
    log.playing(true)
    advance(5_000)
    log.setSpeed(75)
    advance(6_000)
    expect(log.close()).toBe('practice')
    expect(written).toEqual([expect.objectContaining({ durationMs: 11_000, loopIds: [] })])
  })

  it('a setting changed while paused counts only once it plays', () => {
    const { log, written, advance } = setup()
    log.open('rec-1', DEFAULTS)
    log.setSpeed(50)
    advance(60_000)
    log.setSpeed(100)
    log.playing(true)
    advance(30_000)
    expect(log.close()).toBe('play')
    expect(written).toEqual([])
  })

  it('default settings fall back to a play', () => {
    const { log, written, advance } = setup()
    log.open('rec-1', DEFAULTS)
    log.playing(true)
    advance(40_000)
    expect(log.close()).toBe('play')
    expect(written).toEqual([])
  })

  it('practice under ten seconds writes nothing', () => {
    const { log, written, advance } = setup()
    log.open('rec-1', { ...DEFAULTS, speedPercent: 80 })
    log.playing(true)
    advance(9_000)
    expect(log.close()).toBeNull()
    expect(written).toEqual([])
  })

  it('closing resets for the next visit', () => {
    const { log, written, advance } = setup()
    log.open('rec-1', DEFAULTS)
    log.playing(true)
    log.usedLoop('loop-1')
    advance(12_000)
    log.close()
    log.open('rec-1', DEFAULTS)
    log.playing(true)
    advance(12_000)
    expect(log.close()).toBe('play')
    expect(written).toHaveLength(1)
  })

  it('reports no visit that was not practice', () => {
    const { log, closed, advance } = setup()
    log.open('rec-1', DEFAULTS)
    log.playing(true)
    advance(40_000)
    log.playing(false)
    // Set away from normal but never played, which alone is not practice.
    log.setSpeed(80)
    expect(log.close()).toBe('play')
    expect(closed).toEqual([])
  })

  it('reports short practice it does not write, with a setting set but never played', () => {
    const { log, written, closed, advance } = setup()
    log.open('rec-1', DEFAULTS)
    log.playing(true)
    log.usedLoop('loop-1')
    advance(3_000)
    log.playing(false)
    log.setPitch(200)
    expect(log.close()).toBeNull()
    expect(written).toEqual([])
    expect(closed).toEqual([
      {
        recordingId: 'rec-1',
        durationMs: 3_000,
        usedLoops: true,
        usedSpeed: false,
        usedPitch: true,
        usedIsolate: false,
      },
    ])
  })

  it('reports nothing for a visit that never sounded', () => {
    const { log, closed } = setup()
    log.open('rec-1', DEFAULTS)
    log.setSpeed(80)
    log.close()
    expect(closed).toEqual([])
  })

  it('a visit that played only Isolate is practice', () => {
    const { log, written, closed, advance } = setup()
    log.open('rec-1', DEFAULTS)
    log.playing(true)
    advance(5_000)
    log.setIsolate('solo')
    advance(6_000)
    expect(log.close()).toBe('practice')
    expect(written).toEqual([expect.objectContaining({ durationMs: 11_000 })])
    expect(closed).toEqual([expect.objectContaining({ usedIsolate: true })])
  })

  type Setting = 'speedPercent' | 'pitchCents' | 'isolate'
  const apply = (log: PracticeLog, setting: Setting, value: number | IsolateEffect | null) => {
    if (setting === 'speedPercent') log.setSpeed(value as number)
    else if (setting === 'pitchCents') log.setPitch(value as number)
    else log.setIsolate(value as IsolateEffect | null)
  }
  it.each<{ setting: Setting; used: (number | IsolateEffect | null)[]; written: unknown }>([
    { setting: 'speedPercent', used: [], written: 100 },
    { setting: 'speedPercent', used: [75, 100], written: 75 },
    { setting: 'speedPercent', used: [75, 90, 100], written: 90 },
    { setting: 'pitchCents', used: [], written: 0 },
    { setting: 'pitchCents', used: [-100, 0], written: -100 },
    { setting: 'pitchCents', used: [-100, 200, 0], written: 200 },
    { setting: 'isolate', used: [], written: null },
    { setting: 'isolate', used: ['solo'], written: 'solo' },
    { setting: 'isolate', used: ['solo', null], written: 'solo' },
    { setting: 'isolate', used: ['solo', 'mute'], written: 'mute' },
    { setting: 'isolate', used: ['mute', 'solo', null], written: 'solo' },
  ])('$setting used as $used is written as $written', ({ setting, used, written: value }) => {
    const { log, written, advance } = setup()
    log.open('rec-1', DEFAULTS)
    log.usedLoop('loop-1')
    log.playing(true)
    advance(12_000)
    for (const next of used) {
      apply(log, setting, next)
      // The default plays longest, so only the order of use decides.
      advance(next === DEFAULTS[setting] ? 30_000 : 2_000)
    }
    expect(log.close()).toBe('practice')
    expect(written).toEqual([expect.objectContaining({ [setting]: value })])
  })

  it('an isolate setting set but never played still counts as used', () => {
    const { log, closed, advance } = setup()
    log.open('rec-1', DEFAULTS)
    log.usedLoop('loop-1')
    log.playing(true)
    advance(3_000)
    log.playing(false)
    log.setIsolate('solo')
    log.close()
    expect(closed).toEqual([expect.objectContaining({ usedIsolate: true })])
  })

  it('a visit that opens on a non-default isolate setting played it', () => {
    const { log, closed, advance } = setup()
    log.open('rec-1', { ...DEFAULTS, isolate: 'solo' })
    log.playing(true)
    advance(4_000)
    expect(log.close()).toBeNull()
    expect(closed).toEqual([expect.objectContaining({ usedIsolate: true })])
  })
})
