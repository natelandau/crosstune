import { act, renderHook, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import type { PreparedImage } from '../../scans/prepareImage'
import { usePhotoPages } from './usePhotoPages'

// jsdom draws no images, so the test decides when each photo is ready.
const preparing: { resolve: (image: PreparedImage) => void; reject: (error: Error) => void }[] = []
vi.mock('./pageImage', () => ({
  pageImage: () => new Promise((resolve, reject) => preparing.push({ resolve, reject })),
}))
vi.mock('../../scans/thumbnail', () => ({ makeThumbnail: async (blob: Blob) => blob }))

const PREPARED = { blob: new Blob(['x']), width: 3, height: 4 }
const PHOTOS = [new File(['a'], 'a.jpg'), new File(['b'], 'b.jpg')]

const addresses = new Set<string>()
let created = 0
beforeEach(() => {
  preparing.length = 0
  addresses.clear()
  created = 0
  vi.stubGlobal(
    'URL',
    Object.assign(class extends URL {}, {
      createObjectURL: () => {
        const url = `blob:${(created += 1)}`
        addresses.add(url)
        return url
      },
      revokeObjectURL: (url: string) => addresses.delete(url),
    }),
  )
})
afterEach(() => vi.unstubAllGlobals())

async function addPhotos() {
  const onUnreadable = vi.fn()
  const hook = renderHook(() => usePhotoPages(onUnreadable))
  act(() => hook.result.current.add(PHOTOS))
  await waitFor(() => expect(preparing).toHaveLength(1))
  return { ...hook, onUnreadable }
}
const settle = () => act(() => new Promise<void>((resolve) => setTimeout(resolve)))

it('releases the addresses of photos that are cleared', async () => {
  const { result } = await addPhotos()
  preparing[0]!.resolve(PREPARED)
  await waitFor(() => expect(result.current.pages[0]?.image).not.toBeNull())
  expect(addresses.size).toBe(2)
  act(() => result.current.clear())
  expect(addresses.size).toBe(0)
})

it('makes no photo ready and no address after it is gone', async () => {
  const { unmount } = await addPhotos()
  unmount()
  preparing[0]!.resolve(PREPARED)
  await settle()
  expect(addresses.size).toBe(0)
  expect(preparing).toHaveLength(1)
})

it.each([
  ['names a photo that could not be opened', false],
  ['says nothing about one that was cleared', true],
])('%s', async (_, isCleared) => {
  const { result, onUnreadable } = await addPhotos()
  preparing[0]!.reject(new Error('unreadable'))
  await waitFor(() => expect(preparing).toHaveLength(2))
  if (isCleared) act(() => result.current.clear())
  preparing[1]!.resolve(PREPARED)
  await settle()
  expect(onUnreadable.mock.calls).toEqual(isCleared ? [] : [[['a.jpg']]])
  expect(result.current.pages).toHaveLength(isCleared ? 0 : 1)
})
