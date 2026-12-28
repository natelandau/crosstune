import { act, renderHook, waitFor } from '@testing-library/react'
import { expect, it, vi } from 'vitest'
import { createTune, deleteTune } from '../../../commands/tunes'
import type { CrosstuneDb } from '../../../db/schema'
import { openTestDb } from '../../../test/db'
import { dataProviders } from '../../../test/providers'
import { foundTune } from '../foundTune'
import { MERGE_TUNE_GONE } from '../importCopy'
import * as importing from '../importTunes'
import { candidateId } from './sameName'
import { useReview } from './useReview'

const catalogTune = (db: CrosstuneDb, title: string) =>
  createTune(db, { title, composer_names: [] }, { status: 'known', learned_from_names: [] })

async function reviewOf(db: CrosstuneDb, titles: string[]) {
  const onAdded = vi.fn()
  const { result } = renderHook(() => useReview(true, true, onAdded), {
    wrapper: dataProviders({ db }),
  })
  act(() => result.current.start(titles.map((title) => foundTune(title))))
  await waitFor(() => expect(result.current.rowsToWrite).toHaveLength(titles.length))
  const firstRow = result.current.rows[0]!.key
  return { review: result, onAdded, firstRow }
}

it('asks again after a tune to merge into was deleted, and writes nothing', async () => {
  const db = openTestDb()
  const first = await catalogTune(db, 'Lost Girl')
  await catalogTune(db, 'Lost Girl')
  const { review, onAdded, firstRow } = await reviewOf(db, ['Lost Girl', 'Sally Ann'])
  act(() =>
    review.current.answer(firstRow, {
      kind: 'merge',
      with: candidateId('catalog', first.userTuneId),
    }),
  )
  await waitFor(() => expect(review.current.canAdd).toBe(true))

  // Another device's delete that arrives between the press and the write.
  const { importTunes } = importing
  vi.spyOn(importing, 'importTunes').mockImplementationOnce(async (...args) => {
    await deleteTune(db, first.tuneId, { deleteRecordings: false })
    return importTunes(...args)
  })
  await act(async () => {
    await review.current.add()?.catch(() => {})
  })
  await waitFor(() => expect(review.current.leftToChoose).toBe(1))
  expect(review.current.error).toBe(MERGE_TUNE_GONE)
  expect(onAdded).not.toHaveBeenCalled()
  expect(await db.tunes.filter((tune) => !tune.deleted_at).count()).toBe(1)
})

it.each([
  ['a row with no question', [], ['Lost Girl']],
  ['a row that keeps both', ['Lost Girl'], ['Lost Girl', 'Lost Girl']],
])('asks about a tune that arrives just before the write, for %s', async (_, catalog, after) => {
  const db = openTestDb()
  for (const title of catalog) await catalogTune(db, title)
  const { review, onAdded } = await reviewOf(db, ['Lost Girl', 'Sally Ann'])
  act(() => review.current.keepBothForAll())
  await waitFor(() => expect(review.current.canAdd).toBe(true))

  const { importTunes } = importing
  vi.spyOn(importing, 'importTunes').mockImplementationOnce(async (...args) => {
    await catalogTune(db, 'Lost Girl')
    return importTunes(...args)
  })
  await act(async () => {
    // Work that resolves would show the person that the tunes were added.
    await expect(review.current.add()).rejects.toBeInstanceOf(importing.UnansweredNameError)
  })
  await waitFor(() => expect(review.current.leftToChoose).toBe(1))
  expect(review.current.canAdd).toBe(false)
  expect(review.current.error).toBeNull()
  expect(onAdded).not.toHaveBeenCalled()
  expect((await db.tunes.toArray()).map(({ title }) => title)).toEqual(after)

  act(() => review.current.keepBothForAll())
  await act(async () => {
    await review.current.add()
  })
  expect(onAdded).toHaveBeenCalledOnce()
})

it('asks again when another tune with the name arrives after Keep Both', async () => {
  const db = openTestDb()
  await catalogTune(db, 'Lost Girl')
  const { review } = await reviewOf(db, ['Lost Girl'])
  act(() => review.current.keepBothForAll())
  expect(review.current.leftToChoose).toBe(0)
  await act(() => catalogTune(db, 'Sally Ann'))
  await act(() => catalogTune(db, 'Lost Girl'))
  await waitFor(() => expect(review.current.leftToChoose).toBe(1))
  // A tune with another name asks nothing again.
  act(() => review.current.keepBothForAll())
  await act(() => catalogTune(db, 'Angeline'))
  await waitFor(() => expect(review.current.rowsToWrite).toHaveLength(1))
  expect(review.current.leftToChoose).toBe(0)
})

it('does not use an answer again after its question went away', async () => {
  const db = openTestDb()
  await catalogTune(db, 'Lost Girl')
  const { review, firstRow } = await reviewOf(db, ['Lost Girl'])
  act(() => review.current.mergeAll())
  expect(review.current.leftToChoose).toBe(0)
  act(() => review.current.setIncluded(firstRow, false))
  act(() => review.current.setIncluded(firstRow, true))
  expect(review.current.leftToChoose).toBe(1)
})

it('does not keep an answer when the title is edited', async () => {
  const db = openTestDb()
  await catalogTune(db, 'Lost Girl')
  const { review, firstRow } = await reviewOf(db, ['Lost Girl'])
  act(() => review.current.keepBothForAll())
  expect(review.current.leftToChoose).toBe(0)
  act(() => review.current.changeTune(firstRow, { title: 'lost girl' }))
  expect(review.current.leftToChoose).toBe(1)
})

it('takes no late change to a tune that the review no longer has', async () => {
  const { review, firstRow } = await reviewOf(openTestDb(), ['Lost Girl'])
  act(() => review.current.restart([foundTune('Sally Ann')], 0))
  act(() => review.current.changeTune(firstRow, { title: 'Edited' }))
  expect(review.current.rows.map(({ tune }) => tune.title)).toEqual(['Sally Ann'])
})
