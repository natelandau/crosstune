import { act, fireEvent, renderHook, waitFor } from '@testing-library/react'
import { expect, it, vi } from 'vitest'
import type { ReadAllowance } from '../../../api/types'
import type { CrosstuneDb } from '../../../db/schema'
import type { AIReadKind } from '../../../db/types'
import type { SyncEngine } from '../../../sync/types'
import { openTestDb } from '../../../test/db'
import { dataProviders, fakeEngine } from '../../../test/providers'
import { entitlementRow } from '../../../test/rows'
import type { AIReadResult } from './readWithAI'
import { useAllowance } from './useAllowance'

const FREE: ReadAllowance = {
  used: 1,
  limit: 3,
  photo_pages_this_month: 0,
  photo_pages_per_month: null,
  month_resets_on: null,
}

const PREMIUM: ReadAllowance = {
  used: 1,
  limit: null,
  photo_pages_this_month: 0,
  photo_pages_per_month: 100,
  month_resets_on: '2027-01-01',
}

type Answer = ReadAllowance | null

/** Gives the answers in turn to an open import. */
async function openWith(...answers: (Answer | Promise<Answer>)[]) {
  const readAllowance = vi.fn<SyncEngine['readAllowance']>(async () => answers.shift() ?? null)
  const engine = fakeEngine({ readAllowance })
  const db = openTestDb()
  const { result } = renderHook(() => useAllowance(true), {
    wrapper: dataProviders({ db, engine }),
  })
  await waitFor(() => expect(readAllowance).toHaveBeenCalledTimes(1))
  return { result, readAllowance, db }
}

/** An answer of the API that comes only when the test gives it. */
function heldAnswer() {
  let give = (_: Answer) => {}
  const answer = new Promise<Answer>((resolve) => (give = resolve))
  return { answer, give: (value: Answer) => act(async () => give(value)) }
}

it('reads the allowance again when the last read failed', async () => {
  const { result } = await openWith(null, FREE)
  await act(async () => {
    await expect(result.current.latest()).resolves.toEqual(FREE)
  })
})

function goOffline() {
  vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
  window.dispatchEvent(new Event('offline'))
}

it.each<[string, (db: CrosstuneDb, fail: () => Promise<void>) => unknown]>([
  ['offline', goOffline],
  ['once a request got no answer', (_, fail) => fail()],
  [
    'for a person known to have Premium',
    (db) => db.entitlements.put(entitlementRow({ premium_source: 'comp' })),
  ],
])('awaits the limit of the free plan, but not %s', async (_, change) => {
  const held = heldAnswer()
  const { result, db } = await openWith(held.answer, new Promise<Answer>(() => {}))
  expect(result.current.awaitsFreeLimit).toBe(true)
  await act(async () => {
    await change(db, () => held.give(null))
  })
  await waitFor(() => expect(result.current.awaitsFreeLimit).toBe(false))
})

it.each<[AIReadKind, AIReadResult, { used: number; pages: number }]>([
  ['photos', { kind: 'ok', tunes: [] }, { used: 2, pages: 1 }],
  ['photos', { kind: 'unusable' }, { used: 2, pages: 1 }],
  ['photos', { kind: 'failed' }, { used: 1, pages: 0 }],
  ['photos', { kind: 'offline' }, { used: 1, pages: 0 }],
  ['text', { kind: 'ok', tunes: [] }, { used: 2, pages: 0 }],
  ['text', { kind: 'unusable' }, { used: 2, pages: 0 }],
  ['text', { kind: 'failed' }, { used: 1, pages: 0 }],
  ['text', { kind: 'unavailable' }, { used: 1, pages: 0 }],
])('counts a read of %s once AI answered: %o', async (kind, answer, { used, pages }) => {
  const { result } = await openWith(FREE)
  await waitFor(() => expect(result.current.allowance?.used).toBe(1))
  act(() => result.current.startRead(kind)(answer))
  expect(result.current.allowance).toMatchObject({ used, photo_pages_this_month: pages })
  expect(result.current.photosBlock).toBeNull()
})

it('leaves the count of a read to the next answer of the API', async () => {
  const { result } = await openWith(FREE, { ...FREE, used: 2 })
  await waitFor(() => expect(result.current.allowance?.used).toBe(1))
  act(() => result.current.startRead('photos')({ kind: 'ok', tunes: [] }))
  await act(async () => result.current.refresh())
  expect(result.current.allowance?.used).toBe(2)
})

it.each<[string, AIReadResult, Answer, { used: number; pages: number }]>([
  ['answered, and the next refresh fails', { kind: 'ok', tunes: [] }, null, { used: 2, pages: 1 }],
  ['given back by the API', { kind: 'failed' }, FREE, { used: 1, pages: 0 }],
])(
  'counts a read once that the API counted while it was under way: %s',
  async (_, end, next, { used, pages }) => {
    const { result } = await openWith(FREE, { ...FREE, used: 2, photo_pages_this_month: 1 }, next)
    await waitFor(() => expect(result.current.allowance?.used).toBe(1))
    const endRead = result.current.startRead('photos')
    await act(async () => result.current.refresh())
    expect(result.current.allowance?.used).toBe(2)
    act(() => endRead(end))
    expect(result.current.allowance?.used).toBe(2)
    await act(async () => result.current.refresh())
    expect(result.current.allowance).toMatchObject({ used, photo_pages_this_month: pages })
  },
)

it.each<[string, Answer, Answer]>([
  ['is kept when the later request failed', null, PREMIUM],
  ['does not replace a later one', { ...FREE, used: 2 }, { ...FREE, used: 2 }],
])('an answer that comes late %s', async (_, later, expected) => {
  const held = heldAnswer()
  const { result, readAllowance } = await openWith(FREE, held.answer, later)
  await act(async () => result.current.refresh())
  await act(async () => result.current.refresh())
  expect(readAllowance).toHaveBeenCalledTimes(3)
  await held.give(PREMIUM)
  expect(result.current.allowance).toEqual(expected)
})

it.each<[string, Answer, Answer]>([
  ['still gives the free plan', FREE, PREMIUM],
  ['fails', null, PREMIUM],
  ['fails, and only once', null, FREE],
])('asks once more at a key press after the request for Premium %s', async (_, first, next) => {
  const held = heldAnswer()
  const { result, readAllowance, db } = await openWith(FREE, held.answer, next)
  await waitFor(() => expect(result.current.allowance).toEqual(FREE))
  await act(async () => db.entitlements.put(entitlementRow({ premium_source: 'comp' })))
  await waitFor(() => expect(readAllowance).toHaveBeenCalledTimes(2))
  const pressKey = () => act(async () => fireEvent.keyUp(document.body))
  await pressKey()
  expect(readAllowance).toHaveBeenCalledTimes(2)
  await held.give(first)
  await pressKey()
  await pressKey()
  expect(readAllowance).toHaveBeenCalledTimes(3)
  expect(result.current.allowance).toEqual(next)
})

it('ends a limit with a page that was sent after it and read', async () => {
  const { result } = await openWith({ ...FREE, limit: null, photo_pages_per_month: 100 })
  const { startRead } = result.current
  const [first, second] = [startRead('photos'), startRead('photos')]
  act(() => first({ kind: 'limit', limit: 'day' }))
  act(() => second({ kind: 'ok', tunes: [] }))
  expect(result.current.photosBlock).toBe('day')
  act(() => result.current.startRead('photos')({ kind: 'ok', tunes: [] }))
  expect(result.current.photosBlock).toBeNull()
})

it('keeps the last known allowance when a later read fails', async () => {
  const { result, readAllowance } = await openWith(FREE)
  await waitFor(() => expect(result.current.allowance).toEqual(FREE))
  await act(async () => result.current.refresh())
  expect(readAllowance).toHaveBeenCalledTimes(2)
  expect(result.current.allowance).toEqual(FREE)
  await act(async () => {
    await expect(result.current.latest()).resolves.toEqual(FREE)
  })
})
