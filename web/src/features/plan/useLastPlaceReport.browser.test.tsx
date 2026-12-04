import * as Sentry from '@sentry/react'
import { renderHook } from '@testing-library/react'
import Dexie from 'dexie'
import type { ReactNode } from 'react'
import { beforeEach, expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { usePlanOrUnknown } from '../../billing/usePlan'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { dataProviders } from '../../test/providers'
import { entitlementRow, oldestRecordings, recordingRow } from '../../test/rows'
import { ToastProvider } from '../../ui/Toast'
import { recordingAnalytics } from '../../usage/testing'
import { SIZE_LIMIT } from '../capture/recordingSession'
import { BUY_PREMIUM, lastPlaceFilled } from './planCopy'
import { useLastPlaceReport } from './useLastPlaceReport'

vi.mock('@sentry/react', { spy: true })

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
  vi.mocked(Sentry.captureException).mockReset()
})

/** The report on a free plan of five places. */
async function setup() {
  await db.entitlements.put(entitlementRow())
  const analytics = recordingAnalytics()
  const Data = dataProviders({ db, analytics })
  const wrapper = ({ children }: { children: ReactNode }) => (
    <Data>
      <ToastProvider>{children}</ToastProvider>
    </Data>
  )
  const { result } = renderHook(
    () => ({ report: useLastPlaceReport(), limit: usePlanOrUnknown().recordingLimit }),
    { wrapper },
  )
  await expect.poll(() => result.current.limit).toBe(5)
  return { report: result.current.report, sends: () => analytics.sends() }
}

it.each([
  { error: new Dexie.DatabaseClosedError(), captured: 0 },
  { error: new Error('read failed'), captured: 1 },
])(
  'still shows what a save has to say when the recordings cannot be read ($error.message)',
  async ({ error, captured }) => {
    const { report } = await setup()
    vi.spyOn(db.recordings, 'toArray').mockRejectedValue(error)
    await report(['r1'], SIZE_LIMIT)
    await expect.element(page.getByText(SIZE_LIMIT)).toBeVisible()
    expect(Sentry.captureException).toHaveBeenCalledTimes(captured)
  },
)

it('joins what a save has to say with the last place it took', async () => {
  await db.recordings.bulkPut([...oldestRecordings(4), recordingRow('r1')])
  const { report } = await setup()
  await report(['r1'], SIZE_LIMIT)
  await expect.element(page.getByText(`${SIZE_LIMIT} ${lastPlaceFilled(5)}`)).toBeVisible()
  await expect.element(page.getByRole('button', { name: BUY_PREMIUM })).toBeVisible()
})

it.each([
  { held: 3, taken: 'by the second' },
  { held: 4, taken: 'by the first, with the count past the limit' },
])('reports the last place once when two saves overlap, taken $taken', async ({ held }) => {
  const { report, sends } = await setup()
  await db.recordings.bulkPut([
    ...oldestRecordings(held),
    recordingRow('a', { created_at: '2026-11-01T00:00:00.000Z', server_seq: 0 }),
    recordingRow('b', { created_at: '2026-11-01T00:00:01.000Z', server_seq: 0 }),
  ])
  await Promise.all([report(['a']), report(['b'])])
  expect(sends().map((send) => send.name)).toEqual(['recording_limit_reached'])
})
