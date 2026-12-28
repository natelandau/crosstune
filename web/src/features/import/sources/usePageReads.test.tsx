import { act, renderHook, waitFor } from '@testing-library/react'
import { expect, it, vi } from 'vitest'
import type { AIReadOutcome, SyncEngine } from '../../../sync/types'
import { openTestDb } from '../../../test/db'
import { dataProviders, fakeEngine } from '../../../test/providers'
import { usePageReads } from './usePageReads'

it('ends a read that waits for a busy server at a no, and sends the photo anew after it', async () => {
  vi.spyOn(FileReader.prototype, 'readAsDataURL').mockImplementation(function (this: FileReader) {
    this.dispatchEvent(new ProgressEvent('load'))
  })
  const outcomes: AIReadOutcome[] = [{ kind: 'wait', waitSeconds: 60 }]
  const readTunes = vi.fn<SyncEngine['readTunes']>(
    async () => outcomes.shift() ?? { kind: 'ok', tunes: [] },
  )
  const { result } = renderHook(() => usePageReads(), {
    wrapper: dataProviders({ db: openTestDb(), engine: fakeEngine({ readTunes }) }),
  })
  const image = { blob: new Blob(['x']), width: 3, height: 4, url: '', previewUrl: '' }
  const start = () =>
    result.current.start([{ id: 1, image }], {
      isAllowed: async () => true,
      onSend: () => () => {},
      onPageEnd: () => {},
      onIdle: () => {},
      onSettled: () => {},
      onNotAllowed: () => {},
    })
  act(start)
  await waitFor(() => expect(readTunes).toHaveBeenCalledTimes(1))
  act(() => {
    result.current.leave()
    result.current.refuse()
  })
  await waitFor(() => expect(result.current.underWay.size).toBe(0))
  act(start)
  await waitFor(() => expect(result.current.results.get(1)).toEqual({ kind: 'ok', tunes: [] }))
  expect(readTunes).toHaveBeenCalledTimes(2)
})

it('sends no photo whose bytes the browser cannot read, and says so', async () => {
  vi.spyOn(FileReader.prototype, 'readAsDataURL').mockImplementation(function (this: FileReader) {
    this.dispatchEvent(new ProgressEvent('error'))
  })
  const readTunes = vi.fn()
  const { result } = renderHook(() => usePageReads(), {
    wrapper: dataProviders({ db: openTestDb(), engine: fakeEngine({ readTunes }) }),
  })
  const image = { blob: new Blob(['x']), width: 3, height: 4, url: '', previewUrl: '' }
  const given = await act(
    () =>
      new Promise((resolve) => {
        result.current.start([{ id: 1, image }], {
          isAllowed: async () => true,
          onSend: () => () => {},
          onPageEnd: (_, given) => resolve(given),
          onIdle: () => {},
          onSettled: () => {},
          onNotAllowed: () => {},
        })
      }),
  )
  expect(given).toEqual({ kind: 'failed', cause: 'unreadable_file' })
  expect(readTunes).not.toHaveBeenCalled()
})
