import { renderHook } from '@testing-library/react'
import { expect, it, vi } from 'vitest'
import type { AIReadOutcome, SyncEngine } from '../../../sync/types'
import { openTestDb } from '../../../test/db'
import { dataProviders, fakeEngine } from '../../../test/providers'
import type { AIReadResult } from './readWithAI'
import { useTextRead } from './useTextRead'

const READ: AIReadOutcome = { kind: 'ok', tunes: [] }

/** Reads texts with an engine that gives the outcomes in turn. */
function readerWith(...outcomes: AIReadOutcome[]) {
  const readTunes = vi.fn<SyncEngine['readTunes']>(async () => outcomes.shift() ?? READ)
  const { result } = renderHook(() => useTextRead(), {
    wrapper: dataProviders({ db: openTestDb(), engine: fakeEngine({ readTunes }) }),
  })
  const onResult = vi.fn()
  const read = (text: string) =>
    result.current.read(text, {
      isAllowed: async () => true,
      onSend: () => onResult,
      onIdle: () => {},
    })
  const sent = () => readTunes.mock.calls.map(([request]) => request.text)
  return { read, reader: result, sent, onResult }
}

it.each<[string, string, AIReadOutcome[], AIReadResult, string[]]>([
  [
    'ends one that waits for a busy server',
    ' A  B',
    [{ kind: 'wait', waitSeconds: 60 }],
    { kind: 'not_allowed' },
    ['A B', 'A B'],
  ],
  ['keeps the answer of one that was sent', 'AB', [READ], READ, ['A B']],
  ['leaves another text alone', 'C', [READ], READ, ['A B']],
])('a no to a text %s', async (_, refused, outcomes, expected, texts) => {
  const { read, reader, sent } = readerWith(...outcomes)
  const first = read('A B')
  await vi.waitFor(() => expect(sent()).toHaveLength(1))
  reader.current.refuse(refused)
  await expect(first).resolves.toEqual(expected)
  // A read after it is a new one, unless the answer is there.
  await expect(read('A B')).resolves.toEqual(READ)
  expect(sent()).toEqual(texts)
})

it('keeps an answer that gave nothing, and tells it once', async () => {
  const { read, reader, sent, onResult } = readerWith({ kind: 'unusable' })
  for (let time = 0; time < 2; time += 1) {
    await expect(read('A')).resolves.toEqual({ kind: 'unusable' })
  }
  expect(reader.current.hasRead('A')).toBe(true)
  expect(sent()).toEqual(['A'])
  expect(onResult.mock.calls).toEqual([[{ kind: 'unusable' }]])
})

it('sends each text of an import once, whichever was read last', async () => {
  const { read, reader, sent } = readerWith()
  for (const text of ['A', 'B', 'A']) await expect(read(text)).resolves.toEqual(READ)
  expect(sent()).toEqual(['A', 'B'])
  expect(reader.current.hasRead('A')).toBe(true)

  reader.current.stop()
  expect(reader.current.hasRead('A')).toBe(false)
})

it.each([
  ['other line ends', 'A\r\n\r\n B', true],
  ['the line ends of an old Mac', 'A\r\r B', true],
  ['white space at line ends', 'A \t\n  \n B ', true],
  ['empty lines around it', '\n \nA\n\n B\n\n', true],
  ['one empty line less', 'A\n B', false],
  ['white space at the start of a line', 'A\n\nB', false],
])('knows a text again by its words and lines: %s', async (_, changed, isSame) => {
  const { read, reader, sent } = readerWith()
  await read('A\n\n B')
  expect(reader.current.hasRead(changed)).toBe(isSame)
  await read(changed)
  // A text goes out as the person gave it.
  expect(sent()).toEqual(isSame ? ['A\n\n B'] : ['A\n\n B', changed])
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
