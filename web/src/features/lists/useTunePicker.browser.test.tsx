import { renderHook } from '@testing-library/react'
import { act } from 'react'
import { recordingAnalytics } from '../../usage/testing'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { addToList, createList, setTuneInList } from '../../commands/lists'
import * as tunes from '../../commands/tunes'
import { createTune } from '../../commands/tunes'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { dataProviders } from '../../test/providers'
import { LIST_NOT_CHANGED } from './listsCopy'
import { useTunePicker, type TunePicker } from './useTunePicker'

vi.mock('../../commands/lists', { spy: true })
vi.mock('../../commands/tunes', { spy: true })

let db: CrosstuneDb
let listId: string
let joy: string
let hen: string

beforeEach(async () => {
  db = openTestDb()
  listId = await createList(db, 'Tuesday jam')
  joy = (
    await createTune(
      db,
      { composer_names: [], title: "Soldier's Joy" },
      { learned_from_names: [], status: 'known' },
    )
  ).userTuneId
  hen = (
    await createTune(
      db,
      { composer_names: [], title: 'Cluck Old Hen' },
      { learned_from_names: [], status: 'learning' },
    )
  ).userTuneId
})

function setup(open = true) {
  const report = vi.fn(async () => {})
  const analytics = recordingAnalytics()
  const view = renderHook(({ open }) => useTunePicker(open, listId, { report }), {
    wrapper: dataProviders({ db, analytics }),
    initialProps: { open },
  })
  return { ...view, report, analytics }
}

const itemsIn = async () =>
  (await db.list_items.where('list_id').equals(listId).toArray()).filter((i) => !i.deleted_at)

describe('useTunePicker', () => {
  it('marks a tune already in the list as taken', async () => {
    await addToList(db, listId, joy)
    const { result } = setup()
    await expect.poll(() => [...result.current.taken]).toEqual([joy])
    act(() => result.current.setQuery('soldier'))
    await expect
      .poll(() => result.current.matches.matches.map((entry) => entry.userTune.id))
      .toEqual([joy])
    expect(result.current.taken.has(joy)).toBe(true)
  })

  it('reads no catalog while closed, and reads it once open', async () => {
    const { result, rerender } = setup(false)
    await expect.poll(() => result.current.taken.size).toBe(0)
    expect(result.current.matches.entries).toBeUndefined()
    rerender({ open: true })
    await expect.poll(() => result.current.matches.entries?.length).toBe(2)
  })

  it('adds a picked tune keeping the search, and a second pick takes it out', async () => {
    const { result } = setup()
    act(() => result.current.setQuery('cluck'))
    await expect.poll(() => result.current.matches.matches.length).toBe(1)
    act(() => result.current.pick(hen))
    await expect.poll(async () => (await itemsIn()).map((i) => i.user_tune_id)).toEqual([hen])
    await expect.poll(() => result.current.taken.has(hen)).toBe(true)
    expect(result.current.query).toBe('cluck')
    act(() => result.current.pick(hen))
    await expect.poll(async () => (await itemsIn()).length).toBe(0)
    expect(result.current.query).toBe('cluck')
  })

  it('reports the visit once, with every tune added, when the picker closes', async () => {
    const { result, analytics } = setup()
    act(() => result.current.pick(joy))
    act(() => result.current.pick(hen))
    await expect.poll(async () => (await itemsIn()).length).toBe(2)
    await expect.poll(() => result.current.taken.size).toBe(2)
    expect(analytics.sends()).toEqual([])
    act(() => void result.current.dismissed())
    expect(analytics.sends()).toEqual([
      { name: 'tunes_added_to_list', props: { list_id: listId, count_bucket: '1-9' } },
    ])
  })

  it('waits for an add still running at dismissal, and reports nothing for a failed one', async () => {
    const { result, analytics, report } = setup()
    let settle = () => {}
    vi.mocked(setTuneInList).mockImplementationOnce(
      () =>
        new Promise<boolean>((resolve) => {
          settle = () => resolve(true)
        }),
    )
    act(() => result.current.pick(joy))
    act(() => void result.current.dismissed())
    expect(analytics.sends()).toEqual([])
    settle()
    await expect.poll(() => analytics.sends().length).toBe(1)

    vi.mocked(setTuneInList).mockRejectedValueOnce(new Error('Disk full'))
    act(() => result.current.pick(hen))
    act(() => void result.current.dismissed())
    // The rejection is reported in the same turn that releases the add and runs the report check.
    await expect.poll(() => report.mock.calls.length).toBe(1)
    expect(analytics.sends()).toHaveLength(1)
  })

  it('reports an add that finishes after a reopen with its own visit', async () => {
    const { result, rerender, analytics } = setup()
    let settle = () => {}
    vi.mocked(setTuneInList).mockImplementationOnce(
      () =>
        new Promise<boolean>((resolve) => {
          settle = () => resolve(true)
        }),
    )
    act(() => result.current.pick(joy))
    act(() => void result.current.dismissed())
    rerender({ open: false })
    rerender({ open: true })
    settle()
    await expect.poll(() => analytics.sends().length).toBe(1)

    act(() => result.current.pick(hen))
    await expect.poll(async () => (await itemsIn()).map((i) => i.user_tune_id)).toEqual([hen])
    await expect.poll(() => result.current.taken.has(hen)).toBe(true)
    act(() => void result.current.dismissed())
    expect(analytics.sends()).toEqual([
      { name: 'tunes_added_to_list', props: { list_id: listId, count_bucket: '1-9' } },
      { name: 'tunes_added_to_list', props: { list_id: listId, count_bucket: '1-9' } },
    ])
  })

  it('offers to create a tune by the typed title', async () => {
    const { result } = setup()
    act(() => result.current.setQuery('Kesh Jig'))
    await expect
      .poll(() => result.current.matches.outcome)
      .toEqual({ kind: 'create', title: 'Kesh Jig', another: false })
  })

  it('creates a tune by the typed title into the list, keeping the search', async () => {
    const { result, analytics } = setup()
    act(() => result.current.setQuery('Kesh Jig'))
    act(() => result.current.create('Kesh Jig'))
    await expect.poll(() => db.tunes.where('title').equals('Kesh Jig').count()).toBe(1)
    const [tune] = await db.tunes.where('title').equals('Kesh Jig').toArray()
    const userTune = await db.user_tunes.where('tune_id').equals(tune!.id).first()
    await expect
      .poll(async () => (await itemsIn()).map((i) => i.user_tune_id))
      .toEqual([userTune!.id])
    await expect.poll(() => result.current.taken.has(userTune!.id)).toBe(true)
    expect(result.current.query).toBe('Kesh Jig')
    expect(analytics.sends()).toEqual([
      {
        name: 'tune_created',
        props: { source: 'list', fields_set: ['title'], tune_id: tune!.id },
      },
    ])
  })

  it('shows a refused filing of a new tune in the error line', async () => {
    const { result } = setup()
    vi.mocked(addToList).mockRejectedValueOnce(new Error('Disk full'))
    act(() => result.current.create('Kesh Jig'))
    await expect.poll(() => result.current.error).toBe('Disk full')
    expect(await db.tunes.where('title').equals('Kesh Jig').count()).toBe(1)
  })

  it.each([
    {
      change: 'create',
      refuse: () => vi.mocked(tunes.createTune).mockRejectedValueOnce(new Error('Disk full')),
      start: (picker: TunePicker) => picker.create('Kesh Jig'),
    },
    {
      change: 'add',
      refuse: () => vi.mocked(setTuneInList).mockRejectedValueOnce(new Error('Disk full')),
      start: (picker: TunePicker) => picker.pick(joy),
    },
  ])('reports a failed $change that outlives its visit to the page', async ({ refuse, start }) => {
    const { result, rerender, report } = setup()
    refuse()
    act(() => start(result.current))
    act(() => void result.current.dismissed())
    rerender({ open: false })
    await expect
      .poll(() => report.mock.calls)
      .toEqual([[{ message: LIST_NOT_CHANGED, cause: new Error('Disk full') }]])
    expect(result.current.error).toBeNull()
  })

  it('reports a failed add to the page when the page is left with the sheet open', async () => {
    const { result, unmount, report } = setup()
    vi.mocked(setTuneInList).mockRejectedValueOnce(new Error('Disk full'))
    act(() => result.current.pick(joy))
    unmount()
    await expect.poll(() => report.mock.calls).toHaveLength(1)
  })
})
