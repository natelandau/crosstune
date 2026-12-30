import { act, renderHook } from '@testing-library/react'
import { expect, it, onTestFinished, vi } from 'vitest'
import { useWorking, WORK_SUPERSEDED, WORKING_DELAY_MS, type TrackWork } from './useWorking'

it('returns to idle after a failure, once onFailed has run', async () => {
  const onFailed = vi.fn()
  const { result } = renderHook(() =>
    useWorking(() => Promise.reject(new Error('Offline')), { onFailed }),
  )
  await act(async () => {
    result.current.press()
  })
  expect(onFailed).toHaveBeenCalledTimes(1)
  expect(result.current.state).toBe('idle')
})

it('takes another press after a failure', async () => {
  const work = vi.fn(() => Promise.reject(new Error('Offline')))
  const { result } = renderHook(() => useWorking(work))
  await act(async () => {
    result.current.press()
  })
  await act(async () => {
    result.current.press()
  })
  expect(work).toHaveBeenCalledTimes(2)
})

it('ends tracked work that was superseded with no check', async () => {
  const { result } = renderHook(() =>
    useWorking((track: TrackWork) => {
      void track(Promise.resolve(WORK_SUPERSEDED))
    }),
  )
  await act(async () => {
    result.current.press()
  })
  expect(result.current.state).toBe('idle')
})

it('shows the check for tracked work that lands', async () => {
  const { result } = renderHook(() =>
    useWorking((track: TrackWork) => {
      void track(Promise.resolve())
    }),
  )
  await act(async () => {
    result.current.press()
  })
  expect(result.current.state).toBe('done')
})

it('shows only the last work given to it, until that work ends', async () => {
  vi.useFakeTimers()
  onTestFinished(() => {
    vi.useRealTimers()
  })
  const heldWork = () => {
    let end = () => {}
    const promise = new Promise<void>((resolve) => {
      end = resolve
    })
    return { promise, end }
  }
  const first = heldWork()
  const second = heldWork()
  const { result, rerender } = renderHook(
    ({ work }) => useWorking(undefined, { showDone: false, work }),
    { initialProps: { work: first.promise } },
  )
  rerender({ work: second.promise })
  act(() => {
    vi.advanceTimersByTime(WORKING_DELAY_MS)
  })
  await act(async () => first.end())
  expect(result.current.state).toBe('working')
  await act(async () => second.end())
  expect(result.current.state).toBe('idle')
})
