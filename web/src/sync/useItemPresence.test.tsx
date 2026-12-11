import { act, renderHook } from '@testing-library/react'
import type { ReactNode } from 'react'
import { describe, expect, it, vi } from 'vitest'
import { fakeEngine, heldSync } from '../test/fakeSync'
import { SyncContext } from './SyncProvider'
import type { SyncEngine } from './types'
import { useItemPresence } from './useItemPresence'

function setup(
  engine: SyncEngine,
  found: boolean | undefined,
  readFound: () => Promise<boolean> = async () => false,
) {
  return renderHook(
    ({ found: shown }: { found: boolean | undefined }) => useItemPresence(shown, readFound),
    {
      initialProps: { found },
      wrapper: ({ children }: { children: ReactNode }) => (
        <SyncContext.Provider value={engine}>{children}</SyncContext.Provider>
      ),
    },
  )
}

describe('useItemPresence', () => {
  it.each([
    { found: undefined, presence: 'loading' },
    { found: true, presence: 'present' },
  ] as const)('reads $presence while the local read says $found', ({ found, presence }) => {
    const { result } = setup(fakeEngine(), found)
    expect(result.current).toBe(presence)
  })

  it('waits for a sync that started after the page opened before calling the item gone', async () => {
    const run = heldSync()
    const { result } = setup(fakeEngine({ sync: run.sync }), false)
    expect(result.current).toBe('loading')
    expect(run.calls).toBe(1)

    await act(async () => run.finish())
    await expect.poll(() => result.current).toBe('gone')
  })

  it('shows the item the sync brought in', async () => {
    const run = heldSync()
    let stored = false
    const { result, rerender } = setup(fakeEngine({ sync: run.sync }), false, async () => stored)
    stored = true
    await act(async () => run.finish())
    // The page's own read has not caught up with the sync yet.
    expect(result.current).toBe('loading')

    rerender({ found: true })
    expect(result.current).toBe('present')
  })

  it.each([
    {
      case: 'the browser is offline',
      prepare: () => vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false),
      end: () => {},
    },
    {
      case: 'the sync fails',
      prepare: () => {},
      end: (run: ReturnType<typeof heldSync>) => run.fail(new Error('sync failed')),
    },
  ])('calls a missing item gone from local data when $case', async ({ prepare, end }) => {
    prepare()
    const run = heldSync()
    const { result } = setup(fakeEngine({ sync: run.sync }), false)
    await act(async () => end(run))
    await expect.poll(() => result.current).toBe('gone')
  })

  it('calls an item deleted while the page is open gone once a sync ends', async () => {
    const { result, rerender } = setup(fakeEngine(), true)
    expect(result.current).toBe('present')

    rerender({ found: false })
    await expect.poll(() => result.current).toBe('gone')
  })
})
