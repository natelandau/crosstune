import { act, renderHook } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import {
  DONE_HOLD_MS,
  useWorking,
  WORK_SUPERSEDED,
  WORKING_DELAY_MS,
  type TrackWork,
} from './useWorking'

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

describe('over time', () => {
  beforeEach(() => void vi.useFakeTimers())
  afterEach(() => void vi.useRealTimers())

  const settleAfter = (ms: number) => () =>
    new Promise<void>((resolve) => {
      setTimeout(resolve, ms)
    })
  const advance = (ms: number) => act(() => vi.advanceTimersByTimeAsync(ms))

  it('never shows work that ends before the working delay', async () => {
    const quick = WORKING_DELAY_MS - 100
    const { result } = renderHook(() => useWorking(settleAfter(quick)))
    act(() => result.current.press())
    await advance(quick - 1)
    expect(result.current.state).toBe('idle')
    await advance(1)
    expect(result.current.state).toBe('done')
    await advance(DONE_HOLD_MS - 1)
    expect(result.current.state).toBe('done')
  })

  it('ignores a press until the work and its check have ended', async () => {
    const work = vi.fn(settleAfter(1000))
    const { result } = renderHook(() => useWorking(work))
    act(() => result.current.press())
    await advance(400)
    act(() => result.current.press())
    await advance(600)
    expect(result.current.state).toBe('done')
    act(() => result.current.press())
    expect(work).toHaveBeenCalledTimes(1)
  })

  it('skips the check and takes another press when showDone is false', async () => {
    const work = vi.fn(settleAfter(1000))
    const { result } = renderHook(() => useWorking(work, { showDone: false }))
    act(() => result.current.press())
    await advance(WORKING_DELAY_MS)
    expect(result.current.state).toBe('working')
    await advance(1000 - WORKING_DELAY_MS)
    expect(result.current.state).toBe('idle')
    act(() => result.current.press())
    expect(work).toHaveBeenCalledTimes(2)
  })

  it('shows nothing while the person decides, then the work they confirmed', async () => {
    let track!: TrackWork
    const { result } = renderHook(() =>
      useWorking((given: TrackWork) => {
        track = given
      }),
    )
    act(() => result.current.press())
    await advance(2000)
    expect(result.current.state).toBe('idle')
    act(() => void track(settleAfter(1000)()))
    await advance(WORKING_DELAY_MS)
    expect(result.current.state).toBe('working')
    await advance(1000 - WORKING_DELAY_MS)
    expect(result.current.state).toBe('done')
  })
})
