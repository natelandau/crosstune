import { act, renderHook } from '@testing-library/react'
import type { ReactNode } from 'react'
import { it, vi } from 'vitest'
import { AuthProvider } from '../auth/AuthContext'
import { testSession } from '../test/fakeSync'
import { pollStill } from '../test/stillPoll'
import { FIRST_RUN_MOTION } from '../theme/motion'
import { useRecordPulseOnFirstVisit, useRecordPulseRequested } from './recordPulse'

function Session({ children }: { children: ReactNode }) {
  return <AuthProvider value={testSession}>{children}</AuthProvider>
}

it('keeps the pulse when a screen that never claimed it unmounts', async () => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  const requested = renderHook(useRecordPulseRequested)
  renderHook(() => useRecordPulseOnFirstVisit(true), { wrapper: Session })
  await act(async () => vi.advanceTimersByTime(FIRST_RUN_MOTION.settleDelayMs))
  await pollStill(() => requested.result.current).toBe(true)

  const second = renderHook(() => useRecordPulseOnFirstVisit(true), { wrapper: Session })
  await act(async () => vi.advanceTimersByTime(FIRST_RUN_MOTION.settleDelayMs))
  second.unmount()
  await pollStill(() => requested.result.current).toBe(true)
})
