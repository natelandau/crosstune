import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { AIReadOutcome, SyncEngine } from '../../../sync/types'
import { cropArea } from './cropArea'
import { foundOnPage, readWithAI } from './readWithAI'

const READ: AIReadOutcome = { kind: 'ok', tunes: [] }
const NO_REFUSAL = new AbortController().signal
const wait = (waitSeconds: number | null): AIReadOutcome => ({ kind: 'wait', waitSeconds })

beforeEach(() => vi.useFakeTimers())
afterEach(() => vi.useRealTimers())

/** Reads with these answers in turn, the last one again and again, and counts the sends. */
async function read(...answers: AIReadOutcome[]) {
  const send = vi.fn<SyncEngine['readTunes']>(
    async () => (answers.length > 1 ? answers.shift() : answers[0]) ?? READ,
  )
  const { signal } = new AbortController()
  const isAllowed = async () => true
  const outcome = readWithAI({ text: 'x' }, { send, isAllowed, signal, refusal: NO_REFUSAL })
  await vi.runAllTimersAsync()
  return { outcome: await outcome, sends: send.mock.calls.length }
}

describe('readWithAI', () => {
  it.each<[string, AIReadOutcome[], AIReadOutcome, number]>([
    ['sends again after a wait', [wait(3), READ], READ, 2],
    ['sends again after a wait with no time', [wait(null), READ], READ, 2],
    ['gives up on a server that stays busy', [wait(1)], { kind: 'failed' }, 4],
    ['never waits for hours', [wait(7200)], { kind: 'failed' }, 1],
    ['never sends a failed read again', [{ kind: 'failed' }], { kind: 'failed' }, 1],
    [
      'never sends again past a limit',
      [{ kind: 'limit', limit: 'day' }],
      { kind: 'limit', limit: 'day' },
      1,
    ],
  ])('%s', async (_, answers, expected, sends) => {
    await expect(read(...answers)).resolves.toEqual({ outcome: expected, sends })
  })

  it('sends nothing more once it is stopped', async () => {
    const stop = new AbortController()
    const send = vi.fn<SyncEngine['readTunes']>(async () => wait(3))
    const outcome = readWithAI(
      { text: 'x' },
      { send, isAllowed: async () => true, signal: stop.signal, refusal: NO_REFUSAL },
    )
    await vi.advanceTimersByTimeAsync(1000)
    stop.abort()
    await vi.runAllTimersAsync()
    await expect(outcome).resolves.toEqual({ kind: 'failed' })
    expect(send).toHaveBeenCalledTimes(1)
  })

  it.each([
    ['sends nothing without a yes', [false], 0],
    ['sends nothing again once the yes is taken back', [true, false], 1],
  ])('%s', async (_, answers, sends) => {
    const send = vi.fn<SyncEngine['readTunes']>(async () => wait(3))
    const { signal } = new AbortController()
    const isAllowed = async () => answers.shift() ?? false
    const outcome = readWithAI({ text: 'x' }, { send, isAllowed, signal, refusal: NO_REFUSAL })
    await vi.runAllTimersAsync()
    await expect(outcome).resolves.toEqual({ kind: 'not_allowed' })
    expect(send).toHaveBeenCalledTimes(sends)
  })
})

describe('foundOnPage', () => {
  it.each([
    ['?', null],
    ['-', null],
    ['**EDAE**', 'EDAE'],
    ['AEAE', 'AEAE'],
    [null, null],
  ])('reads the tuning %s as %s', (tuning, expected) => {
    const tune = foundOnPage(
      {
        title: 'Elzics Farewll',
        key: 'A',
        modes: [],
        tuning,
        status: 'known',
        genre: null,
        tune_type: null,
        learned_from_names: ['Rachel'],
        performer: null,
        url: 'https://youtu.be/x',
        hard_to_read: true,
        position: null,
        not_imported: ['Key H'],
      },
      1,
    )
    expect(tune).toMatchObject({
      title: 'Elzics Farewll',
      looseTuning: expected,
      learnedFromNames: ['Rachel'],
      links: [{ url: 'https://youtu.be/x', title: null }],
      hardToRead: true,
      page: 1,
      notImported: ['Key H'],
    })
  })
})

describe('cropArea', () => {
  const inside = { left: 0.2, top: 0.4, right: 0.8, bottom: 0.44 }

  it('shows more than the line and stays on the page', () => {
    const area = cropArea(inside)
    expect(area?.left).toBeLessThan(inside.left)
    expect(area?.top).toBeCloseTo(0.36)
    expect(area?.bottom).toBeCloseTo(0.48)
    expect(cropArea({ left: 0, top: 0.01, right: 1, bottom: 0.99 })).toEqual({
      left: 0,
      top: 0,
      right: 1,
      bottom: 1,
    })
  })

  it.each([
    ['below the page', { ...inside, bottom: 1.2 }],
    ['before the page', { ...inside, left: -0.1 }],
    ['with no height', { ...inside, bottom: inside.top }],
    ['with its sides swapped', { ...inside, right: 0.1 }],
  ])('has no crop for a position %s', (_, position) => {
    expect(cropArea(position)).toBeNull()
  })
})
