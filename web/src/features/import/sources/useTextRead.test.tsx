import { renderHook } from '@testing-library/react'
import { expect, it, vi } from 'vitest'
import type { AIReadOutcome, SyncEngine } from '../../../sync/types'
import { openTestDb } from '../../../test/db'
import { dataProviders, fakeEngine } from '../../../test/providers'
import { useTextRead } from './useTextRead'

const READ: AIReadOutcome = { kind: 'ok', tunes: [] }

/** Reads texts with an engine that gives the outcomes in turn. */
function readerWith(...outcomes: AIReadOutcome[]) {
  const readTunes = vi.fn<SyncEngine['readTunes']>(async () => outcomes.shift() ?? READ)
  const { result } = renderHook(() => useTextRead(), {
    wrapper: dataProviders({ db: openTestDb(), engine: fakeEngine({ readTunes }) }),
  })
  const read = (text: string) =>
    result.current.read(text, { isAllowed: async () => true, onIdle: () => {} })
  return { read, reader: result, sent: () => readTunes.mock.calls.map(([request]) => request.text) }
}

it('sends each text of an import once, whichever was read last', async () => {
  const { read, reader, sent } = readerWith()
  for (const text of ['A', 'B', 'A']) await expect(read(text)).resolves.toEqual(READ)
  expect(sent()).toEqual(['A', 'B'])
  expect(reader.current.hasRead('A')).toBe(true)

  reader.current.stop()
  expect(reader.current.hasRead('A')).toBe(false)
})

it.each<AIReadOutcome>([{ kind: 'failed' }, { kind: 'offline' }])(
  'sends a text again after a read that is $kind',
  async (outcome) => {
    const { read, reader, sent } = readerWith(outcome, READ)
    await expect(read('A')).resolves.toEqual(outcome)
    expect(reader.current.hasRead('A')).toBe(false)
    await expect(read('A')).resolves.toEqual(READ)
    expect(sent()).toEqual(['A', 'A'])
  },
)
