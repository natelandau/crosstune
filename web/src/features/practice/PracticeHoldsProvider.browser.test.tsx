import { renderHook } from '@testing-library/react'
import type { ReactNode } from 'react'
import { describe, expect, it, vi } from 'vitest'
import { PracticeHoldsProvider } from './PracticeHoldsProvider'
import { usePracticeHolds } from './practiceHolds'

function setup() {
  const wrapper = ({ children }: { children: ReactNode }) => (
    <PracticeHoldsProvider>{children}</PracticeHoldsProvider>
  )
  return renderHook(() => usePracticeHolds(), { wrapper })
}

const TRIM = { speedPercent: 100, pitchCents: 0, isolate: null, trimming: true }

describe('PracticeHoldsProvider', () => {
  it('tells each subscriber of every change', () => {
    const { result } = setup()
    const listener = vi.fn()
    const unsubscribe = result.current.subscribe(listener)
    result.current.hold('r1', TRIM)
    result.current.hold('r1', null)
    expect(listener).toHaveBeenCalledTimes(2)
    unsubscribe()
    result.current.hold('r1', TRIM)
    expect(listener).toHaveBeenCalledTimes(2)
  })
})
