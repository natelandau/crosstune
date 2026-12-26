import { act, renderHook } from '@testing-library/react'
import { beforeEach, describe, expect, it } from 'vitest'
import { openTestDb } from '../../../test/db'
import { dataProviders } from '../../../test/providers'
import { placeRow, recordingRow } from '../../../test/rows'
import { clearOpenPlace } from '../../../ui/openPlaceSession'
import type { CrosstuneDb } from '../../../db/schema'
import type { LocalRecording } from '../../../db/types'
import { arrangedViews, DEFAULT_SORT } from '../arrangeRecordings'
import type { RecordingView } from '../useRecordings'
import { useMapPlaces } from './useMapPlaces'

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
  clearOpenPlace()
})

const view = (recording: LocalRecording): RecordingView => ({
  recording,
  file: undefined,
  tuneId: null,
  tuneTitle: null,
  tuneKey: null,
  holdsSplitAudio: false,
})

const AT_BARN = { place_lat: 36.66, place_lon: -80.92, place_name: 'The barn' }
const barn = (id: string, extra: Partial<LocalRecording> = {}) =>
  view(recordingRow(id, { ...AT_BARN, ...extra }))
const porch = (id: string) =>
  view(recordingRow(id, { place_lat: 35.1, place_lon: -82.4, place_name: 'The porch' }))
const nowhere = (id: string) => view(recordingRow(id))

function setup(listed: readonly RecordingView[] | null) {
  return renderHook((shown) => useMapPlaces(shown, DEFAULT_SORT), {
    wrapper: dataProviders({ db }),
    initialProps: listed,
  })
}

const openIds = (result: ReturnType<typeof setup>['result']) =>
  result.current.openArrangement &&
  arrangedViews(result.current.openArrangement).map(({ recording }) => recording.id)

async function openBarn(listed: readonly RecordingView[]) {
  const hook = setup(listed)
  await expect.poll(() => hook.result.current.places.length).toBeGreaterThan(0)
  const place = hook.result.current.places.find(({ name }) => name === 'The barn')!
  act(() => hook.result.current.setOpen(place))
  expect(hook.result.current.open?.name).toBe('The barn')
  return hook
}

describe('useMapPlaces', () => {
  it('counts the listed recordings without a location', async () => {
    const { result, rerender } = setup([barn('r1'), nowhere('r2'), nowhere('r3')])
    await expect.poll(() => result.current.places.length).toBe(1)
    expect(result.current.withoutLocation).toBe(2)
    rerender([barn('r1'), nowhere('r2')])
    expect(result.current.withoutLocation).toBe(1)
  })

  it('gives the same places after a sort, a file write, or a time away from the map', async () => {
    const { result, rerender } = setup([barn('r1'), barn('r2'), porch('r3')])
    await expect.poll(() => result.current.places.length).toBe(2)
    const { places } = result.current
    rerender([porch('r3'), barn('r2'), barn('r1')])
    expect(result.current.places).toBe(places)
    rerender(null)
    expect(result.current.places).toBe(places)
  })

  it('arranges the rows of the open place alone', async () => {
    const { result } = await openBarn([barn('r1'), porch('r2'), barn('r3')])
    expect(openIds(result)?.sort()).toEqual(['r1', 'r3'])
  })

  it('keeps a place open when naming its location changes its key', async () => {
    const { result, rerender } = await openBarn([barn('r1'), barn('r2'), porch('r3')])
    await db.places.put(placeRow('p1', 'Big barn'))
    rerender([barn('r1', { place_id: 'p1' }), barn('r2', { place_id: 'p1' }), porch('r3')])
    await expect.poll(() => result.current.open?.key).toBe('id:p1')
  })

  it.each<[string, Record<string, string>, string]>([
    [
      'holds most of the recordings it had',
      { r1: 'The shed', r2: 'The mill', r3: 'The mill', r4: 'The mill' },
      'name:the mill',
    ],
    [
      'comes first of two that hold as many',
      { r1: 'The shed', r2: 'The shed', r3: 'The mill', r4: 'The mill' },
      'name:the mill',
    ],
  ])('follows the place that %s', async (_case, names, expected) => {
    const ids = Object.keys(names)
    const { result, rerender } = await openBarn(ids.map((id) => barn(id)))
    rerender(ids.map((id) => barn(id, { place_name: names[id] })))
    expect(result.current.open?.key).toBe(expected)
  })

  it('closes a place once no recording of it is listed, and leaves it closed', async () => {
    const { result, rerender } = await openBarn([barn('r1'), porch('r2')])
    rerender([porch('r2')])
    expect(result.current.open).toBeNull()
    expect(result.current.openArrangement).toBeNull()
    rerender([barn('r1'), porch('r2')])
    expect(result.current.open).toBeNull()
  })

  it('keeps the open place for the next screen, through the wait for its recordings', async () => {
    const first = await openBarn([barn('r1')])
    first.unmount()
    const { result, rerender } = setup(null)
    expect(result.current.open).toBeNull()
    rerender([barn('r1')])
    await expect.poll(() => result.current.open?.name).toBe('The barn')
  })

  it('forgets the open place on request', async () => {
    const { result } = await openBarn([barn('r1')])
    act(() => clearOpenPlace())
    expect(result.current.open).toBeNull()
  })
})
