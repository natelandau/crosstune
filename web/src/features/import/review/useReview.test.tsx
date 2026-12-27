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
  const { result } = renderHook(() => useReview(true, onAdded), { wrapper: dataProviders({ db }) })
  act(() => result.current.start(titles.map((title) => foundTune(title))))
  await waitFor(() => expect(result.current.rowsToWrite).toHaveLength(titles.length))
  return { review: result, onAdded }
}

it('asks again after a tune to merge into was deleted, and writes nothing', async () => {
  const db = openTestDb()
  const first = await catalogTune(db, 'Lost Girl')
  await catalogTune(db, 'Lost Girl')
  const { review, onAdded } = await reviewOf(db, ['Lost Girl', 'Sally Ann'])
  act(() =>
    review.current.answer('0', {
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

it('does not use an answer again after its question went away', async () => {
  const db = openTestDb()
  await catalogTune(db, 'Lost Girl')
  const { review } = await reviewOf(db, ['Lost Girl'])
  act(() => review.current.mergeAll())
  expect(review.current.leftToChoose).toBe(0)
  act(() => review.current.setIncluded('0', false))
  act(() => review.current.setIncluded('0', true))
  expect(review.current.leftToChoose).toBe(1)
})

it('does not keep an answer when the title is edited', async () => {
  const db = openTestDb()
  await catalogTune(db, 'Lost Girl')
  const { review } = await reviewOf(db, ['Lost Girl'])
  act(() => review.current.keepBothForAll())
  expect(review.current.leftToChoose).toBe(0)
  act(() => review.current.changeTune('0', { title: 'lost girl' }))
  expect(review.current.leftToChoose).toBe(1)
})
