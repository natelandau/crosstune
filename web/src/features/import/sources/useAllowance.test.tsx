import { act, renderHook, waitFor } from '@testing-library/react'
import { expect, it, vi } from 'vitest'
import type { ReadAllowance } from '../../../api/types'
import type { SyncEngine } from '../../../sync/types'
import { openTestDb } from '../../../test/db'
import { dataProviders, fakeEngine } from '../../../test/providers'
import { useAllowance } from './useAllowance'

const FREE: ReadAllowance = {
  used: 1,
  limit: 3,
  photo_pages_this_month: 0,
  photo_pages_per_month: null,
  month_resets_on: null,
}

/** Gives the answers in turn to an open import. */
async function openWith(...answers: (ReadAllowance | null)[]) {
  const readAllowance = vi.fn<SyncEngine['readAllowance']>(async () => answers.shift() ?? null)
  const engine = fakeEngine({ readAllowance })
  const { result } = renderHook(() => useAllowance(true), {
    wrapper: dataProviders({ db: openTestDb(), engine }),
  })
  await waitFor(() => expect(readAllowance).toHaveBeenCalledTimes(1))
  return { result, readAllowance }
}

it('reads the allowance again when the last read failed', async () => {
  const { result } = await openWith(null, FREE)
  await act(async () => {
    await expect(result.current.latest()).resolves.toEqual(FREE)
  })
})

it('counts the pages that were read since the allowance was', async () => {
  const { result } = await openWith(FREE, { ...FREE, used: 2 })
  await waitFor(() => expect(result.current.allowance?.used).toBe(1))
  act(() => result.current.startPhotoRead()({ kind: 'ok', tunes: [] }))
  expect(result.current.allowance?.used).toBe(2)
  act(() => result.current.startPhotoRead()({ kind: 'offline' }))
  expect(result.current.allowance?.used).toBe(2)
  // The next answer of the API counts the page itself.
  await act(async () => result.current.refresh())
  expect(result.current.allowance?.used).toBe(2)
})

it('ends a limit with a page that was sent after it and read', async () => {
  const { result } = await openWith({ ...FREE, limit: null, photo_pages_per_month: 100 })
  const [first, second] = [result.current.startPhotoRead(), result.current.startPhotoRead()]
  act(() => first({ kind: 'limit', limit: 'day' }))
  act(() => second({ kind: 'ok', tunes: [] }))
  expect(result.current.photosBlock).toBe('day')
  act(() => result.current.startPhotoRead()({ kind: 'ok', tunes: [] }))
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
