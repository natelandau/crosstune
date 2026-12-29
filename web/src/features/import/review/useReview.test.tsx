import { act, renderHook, waitFor } from '@testing-library/react'
import { expect, it, vi } from 'vitest'
import { addToList, createList, deleteList, renameList } from '../../../commands/lists'
import { createTune, deleteTune, updateTune } from '../../../commands/tunes'
import type { CrosstuneDb } from '../../../db/schema'
import { openTestDb } from '../../../test/db'
import { dataProviders } from '../../../test/providers'
import { recordingAnalytics } from '../../../usage/testing'
import { foundTune, type FoundTune } from '../foundTune'
import { CHOSEN_LIST_GONE, MERGE_TUNE_GONE } from '../importCopy'
import * as importing from '../importTunes'
import { candidateId } from './sameName'
import { NEW_LIST, useReview, type ReviewOrigin, type ReviewSession } from './useReview'

const catalogTune = (db: CrosstuneDb, title: string) =>
  createTune(db, { title, composer_names: [] }, { status: 'known', learned_from_names: [] })

async function reviewOf(
  db: CrosstuneDb,
  found: (string | FoundTune)[],
  analytics = recordingAnalytics(),
) {
  const tunes = found.map((one) => (typeof one === 'string' ? foundTune(one) : one))
  const onAdded = vi.fn()
  const { result } = renderHook(() => useReview(true, true, onAdded), {
    wrapper: dataProviders({ db, analytics }),
  })
  act(() => result.current.start(tunes, { source: 'paste', reader: 'plain', readKey: tunes }))
  await waitFor(() => expect(result.current.rowsToWrite).toHaveLength(tunes.length))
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

it.each([
  { target: 'a catalog tune', catalog: ['Lost Girl'], when: 'during the review' },
  { target: 'a catalog tune', catalog: ['Lost Girl'], when: 'just before the write' },
  { target: 'an earlier row', catalog: [], when: 'during the review' },
  { target: 'an earlier row', catalog: [], when: 'just before the write' },
])('keeps a merge into $target when a tune with a name arrives $when', async (c) => {
  const db = openTestDb()
  for (const title of c.catalog) await catalogTune(db, title)
  const { review, onAdded } = await reviewOf(db, [
    'Lost Girl',
    foundTune('Lost Girl', { alternateTitles: ['Lost Lad'] }),
  ])
  act(() => review.current.mergeAll())
  expect(review.current.leftToChoose).toBe(0)

  if (c.when === 'during the review') {
    await act(() => catalogTune(db, 'Lost Lad'))
    await waitFor(() => expect(review.current.questions.at(-1)?.candidates).toHaveLength(2))
    expect(review.current.leftToChoose).toBe(0)
  } else {
    const { importTunes } = importing
    vi.spyOn(importing, 'importTunes').mockImplementationOnce(async (...args) => {
      await catalogTune(db, 'Lost Lad')
      return importTunes(...args)
    })
  }
  await act(async () => {
    await review.current.add()
  })
  expect(onAdded).toHaveBeenCalledOnce()
  expect((await db.tunes.toArray()).map(({ title }) => title).toSorted()).toEqual([
    'Lost Girl',
    'Lost Lad',
  ])
})

it('keeps a merge with a tune that a sync renames, until the title of the row is edited', async () => {
  const db = openTestDb()
  const { tuneId } = await catalogTune(db, 'Lost Girl')
  const { review, firstRow } = await reviewOf(db, ['Lost Girl'])
  act(() => review.current.mergeAll())
  await act(() => updateTune(db, tuneId, { title: 'Lost Lad' }))
  await waitFor(() => expect(review.current.rowsToWrite[0]?.mergeInto?.tune.title).toBe('Lost Lad'))
  expect(review.current.canAdd).toBe(true)
  act(() => review.current.changeTune(firstRow, { title: 'Lost lad' }))
  expect(review.current.leftToChoose).toBe(1)
})

/** A review whose first row was merged into a catalog tune that a sync then deleted. */
async function reviewOfDeleted() {
  const db = openTestDb()
  const { tuneId } = await catalogTune(db, 'Lost Girl')
  const { review, firstRow, onAdded } = await reviewOf(db, ['Lost Girl', 'Sally Ann'])
  act(() => review.current.mergeAll())
  expect(review.current.mergeCount).toBe(1)
  await act(() => deleteTune(db, tuneId, { deleteRecordings: false }))
  await waitFor(() => expect(review.current.mergeCount).toBe(0))
  const add = () => act(async () => void (await review.current.add()?.catch(() => {})))
  return { db, review, firstRow, onAdded, add }
}

it.each([
  { name: 'was not touched', touch: () => {} },
  {
    name: 'was unchecked and checked again',
    touch: (review: ReviewSession, row: string) => {
      review.setIncluded(row, false)
      review.setIncluded(row, true)
    },
  },
])('says once that the tune of a merge is gone when the row $name', async ({ touch }) => {
  const { db, review, firstRow, onAdded, add } = await reviewOfDeleted()
  act(() => touch(review.current, firstRow))
  await add()
  expect(review.current.error).toBe(MERGE_TUNE_GONE)
  expect(onAdded).not.toHaveBeenCalled()
  expect(await db.tunes.filter((tune) => !tune.deleted_at).count()).toBe(0)
  await add()
  expect(onAdded).toHaveBeenCalledOnce()
})

it.each([
  {
    name: 'has a new answer',
    settle: async (db: CrosstuneDb, review: { current: ReviewSession }) => {
      await act(() => catalogTune(db, 'Lost Girl'))
      await waitFor(() => expect(review.current.leftToChoose).toBe(1))
      act(() => review.current.keepBothForAll())
    },
  },
  {
    name: 'has a new title',
    settle: async (_: CrosstuneDb, review: { current: ReviewSession }, row: string) =>
      act(() => review.current.changeTune(row, { title: 'Lost Lad' })),
  },
  {
    name: 'is unchecked',
    settle: async (_: CrosstuneDb, review: { current: ReviewSession }, row: string) =>
      act(() => review.current.setIncluded(row, false)),
  },
])('does not say that the tune of a merge is gone when the row $name', async ({ settle }) => {
  const { db, review, firstRow, onAdded, add } = await reviewOfDeleted()
  await settle(db, review, firstRow)
  await add()
  expect(onAdded).toHaveBeenCalledOnce()
})

it.each<{
  name: string
  gone: ('list' | 'tune')[]
  when: 'during the review' | 'just before the write'
  choose?: (review: ReviewSession, otherId: string) => void
  messages: string[]
  listedOn: string[]
}>([
  {
    name: 'says once that the list is gone',
    gone: ['list'],
    when: 'during the review',
    messages: [CHOSEN_LIST_GONE],
    listedOn: [],
  },
  {
    name: 'says once that the list is gone',
    gone: ['list'],
    when: 'just before the write',
    messages: [CHOSEN_LIST_GONE],
    listedOn: [],
  },
  {
    name: 'says first that the tune of a merge is gone',
    gone: ['tune', 'list'],
    when: 'during the review',
    messages: [MERGE_TUNE_GONE, CHOSEN_LIST_GONE],
    listedOn: [],
  },
  {
    name: 'says first that the tune of a merge is gone',
    gone: ['tune', 'list'],
    when: 'just before the write',
    messages: [MERGE_TUNE_GONE, CHOSEN_LIST_GONE],
    listedOn: [],
  },
  {
    name: 'says nothing after the choice of another list',
    gone: ['list'],
    when: 'during the review',
    choose: (review, otherId) => review.setListKey(otherId),
    messages: [],
    listedOn: ['Festival'],
  },
  {
    name: 'says nothing after the choice of a new list',
    gone: ['list'],
    when: 'during the review',
    choose: (review) => {
      review.setListKey(NEW_LIST)
      review.setListName('Jam')
    },
    messages: [],
    listedOn: ['Jam'],
  },
  {
    name: 'says nothing after the choice of None',
    gone: ['list'],
    when: 'during the review',
    choose: (review) => review.setListKey(null),
    messages: [],
    listedOn: [],
  },
])('$name when a sync deletes $gone $when', async ({ gone, when, choose, messages, listedOn }) => {
  const db = openTestDb()
  const { tuneId } = await catalogTune(db, 'Lost Girl')
  const chosenId = await createList(db, 'Learning')
  const otherId = await createList(db, 'Festival')
  const { review, onAdded } = await reviewOf(db, ['Lost Girl', 'Sally Ann'])
  await waitFor(() => expect(review.current.lists).toHaveLength(2))
  act(() => {
    review.current.mergeAll()
    review.current.setListKey(chosenId)
  })
  const sync = async () => {
    if (gone.includes('list')) await deleteList(db, chosenId)
    if (gone.includes('tune')) await deleteTune(db, tuneId, { deleteRecordings: false })
  }
  if (when === 'during the review') {
    await act(sync)
    await waitFor(() => expect(review.current.listKey).toBeNull())
    await waitFor(() => expect(review.current.mergeCount).toBe(gone.includes('tune') ? 0 : 1))
  } else {
    const { importTunes } = importing
    vi.spyOn(importing, 'importTunes').mockImplementationOnce(async (...args) => {
      await sync()
      return importTunes(...args)
    })
  }
  if (choose) act(() => choose(review.current, otherId))

  const add = () => act(async () => void (await review.current.add()?.catch(() => {})))
  for (const message of messages) {
    await add()
    expect(review.current.error).toBe(message)
    expect(review.current.listKey).toBeNull()
    expect(onAdded).not.toHaveBeenCalled()
    expect(await db.tunes.filter(({ title }) => title === 'Sally Ann').count()).toBe(0)
  }
  await add()
  expect(onAdded).toHaveBeenCalledOnce()
  const items = await db.list_items.toArray()
  const listIds = [...new Set(items.map((item) => item.list_id))]
  expect((await db.lists.bulkGet(listIds)).map((list) => list?.name)).toEqual(listedOn)
})

it('keeps a chosen list that a sync renames', async () => {
  const db = openTestDb()
  const listId = await createList(db, 'Learning')
  const { review, onAdded } = await reviewOf(db, ['Lost Girl'])
  await waitFor(() => expect(review.current.lists).toHaveLength(1))
  act(() => review.current.setListKey(listId))
  await act(() => renameList(db, listId, 'Festival'))
  await waitFor(() => expect(review.current.lists).toEqual([{ id: listId, name: 'Festival' }]))
  await act(async () => {
    await review.current.add()
  })
  expect(onAdded).toHaveBeenCalledWith(expect.objectContaining({ listId }))
})

it('keeps Keep Both when another row changes', async () => {
  const db = openTestDb()
  await catalogTune(db, 'Lost Girl')
  const { review } = await reviewOf(db, ['Lost Girl', 'Sally Ann'])
  act(() => review.current.keepBothForAll())
  const second = review.current.rows[1]!.key
  act(() => review.current.changeTune(second, { title: 'Angeline' }))
  act(() => review.current.setIncluded(second, false))
  expect(review.current.questions).toMatchObject([{ answer: { kind: 'keepBoth' } }])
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

it.each<[string, Partial<ReviewOrigin>, 'added' | 'closed' | null, number]>([
  ['the same text', {}, null, 1],
  ['the same text from another source', { source: 'file' }, null, 2],
  ['the same text read in another way', { reader: 'ai' }, null, 2],
  ['the same text after its tunes were added', {}, 'added', 2],
  ['the same text after the import was closed', {}, 'closed', 2],
])('reports a review once for each read: %s', async (_, change, end, count) => {
  const analytics = recordingAnalytics()
  const { result, rerender } = renderHook(
    (isActive: boolean) => useReview(isActive, true, () => {}),
    { wrapper: dataProviders({ db: openTestDb(), analytics }), initialProps: true },
  )
  const origin: ReviewOrigin = { source: 'paste', reader: 'plain', readKey: 'text' }
  // Two titles, so the second start asks nothing about a tune that the first one added.
  const startWith = async (title: string, from: ReviewOrigin) => {
    act(() => result.current.start([foundTune(title)], from))
    await waitFor(() => expect(result.current.canAdd).toBe(true))
  }
  await startWith('Lost Girl', origin)
  if (end === 'added') await act(async () => result.current.add())
  if (end === 'closed') {
    act(() => result.current.reset())
    rerender(false)
    rerender(true)
  }
  await startWith('Sally Ann', { ...origin, ...change })
  const reviewed = analytics.sends().filter(({ name }) => name === 'import_reviewed')
  expect(reviewed).toHaveLength(count)
})

it('stores a name that was changed everywhere on each tune learned from the person', async () => {
  const db = openTestDb()
  const from = (title: string, ...names: string[]) => foundTune(title, { learnedFromNames: names })
  const { review } = await reviewOf(db, [
    from('Lost Girl', 'Bruce'),
    from('Sally Ann', 'Rayna', 'bruce'),
    from('Angeline', 'Rayna'),
  ])
  act(() => review.current.renameLearnedFrom('Bruce', 'Bruce Molsky'))
  await act(async () => {
    await review.current.add()
  })
  const titles = new Map((await db.tunes.toArray()).map(({ id, title }) => [id, title]))
  const stored = (await db.user_tunes.toArray()).map((row) => [
    titles.get(row.tune_id),
    row.learned_from_names,
  ])
  expect(Object.fromEntries(stored)).toEqual({
    'Lost Girl': ['Bruce Molsky'],
    'Sally Ann': ['Rayna', 'Bruce Molsky'],
    Angeline: ['Rayna'],
  })
})

it('reports no tunes added to a list that already had them all', async () => {
  const db = openTestDb()
  const listId = await createList(db, 'Jam')
  const { userTuneId } = await catalogTune(db, 'Lost Girl')
  await addToList(db, listId, userTuneId)
  const analytics = recordingAnalytics()
  const { review } = await reviewOf(db, ['Lost Girl'], analytics)
  act(() => {
    review.current.mergeAll()
    review.current.setListKey(listId)
  })
  await act(async () => {
    await review.current.add()
  })
  const names = analytics.sends().map(({ name }) => name)
  expect(names).toContain('import_completed')
  expect(names).not.toContain('tunes_added_to_list')
})

it('takes no late change to a tune that the review no longer has', async () => {
  const { review, firstRow } = await reviewOf(openTestDb(), ['Lost Girl'])
  const tunes = [foundTune('Sally Ann')]
  act(() => review.current.start(tunes, { source: 'paste', reader: 'plain', readKey: tunes }))
  act(() => review.current.changeTune(firstRow, { title: 'Edited' }))
  expect(review.current.rows.map(({ tune }) => tune.title)).toEqual(['Sally Ann'])
})
