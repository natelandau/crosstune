import { act, render } from '@testing-library/react'
import { useLayoutEffect } from 'react'
import { describe, expect, it, onTestFinished, vi } from 'vitest'
import { page } from 'vitest/browser'
import { AuthProvider, type AuthSession } from '../../auth/AuthContext'
import { SPLASH_LABEL } from '../../auth/links'
import { DbContext } from '../../db/DbProvider'
import { openTestDb } from '../../test/db'
import { testSession } from '../../test/providers'
import { sessionToken } from '../../test/sessionToken'
import { elementStill, pollStill } from '../../test/stillPoll'
import { NEW_ACCOUNT_HOLD_MS } from '../../theme/motion'
import { useWalkthroughOpen } from '../../ui/firstRunSignal'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { useSyncStatus, useTransferStatus } from '../../sync/SyncProvider'
import { settleHistoryAfterTest } from './browserBackForTest'
import { NewAccountProvider, NewAccountSyncProvider } from './NewAccountProvider'
import {
  clearWalkthroughPending,
  isWalkthroughPending,
  markWalkthroughPending,
} from './pendingWalkthrough'
import { WalkthroughGate } from './WalkthroughGate'
import { SKIP, WALKTHROUGH_LABEL } from './walkthroughCopy'

const NOW = Date.UTC(2026, 11, 5, 12)
const THIRTY_DAYS_MS = 30 * 24 * 60 * 60_000
const CATALOG = 'The catalog'
const OPEN_PROBE = 'Walkthrough open'
const EMPTY_PULL = { rows: [], next_since: 0, has_more: false }

/** Holds every API request until the test answers it, with the account-created header or none. */
function heldApi() {
  let answer: (accountCreated: string | null) => void = () => {}
  const answered = new Promise<string | null>((resolve) => {
    answer = resolve
  })
  vi.spyOn(globalThis, 'fetch').mockImplementation(async () => {
    const accountCreated = await answered
    const headers: Record<string, string> = { 'content-type': 'application/json' }
    if (accountCreated !== null) headers['X-Account-Created'] = accountCreated
    return new Response(JSON.stringify(EMPTY_PULL), { status: 200, headers })
  })
  return {
    answer: async (accountCreated: string | null) => {
      await act(async () => answer(accountCreated))
    },
  }
}

/**
 * Mounts the gate over a stand-in catalog, which records whether the walkthrough's dialog was
 * already on the page when the catalog first appeared.
 */
function renderGate({
  createdAt,
  userId = testSession.userId,
}: {
  createdAt: Date
  userId?: string
}) {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  onTestFinished(() => clearWalkthroughPending(userId))
  settleHistoryAfterTest()
  const session: AuthSession = {
    ...testSession,
    userId,
    getToken: async () => sessionToken(userId),
    createdAt,
  }
  const catalogShownWithWalkthrough: boolean[] = []
  function Catalog() {
    // Runs after the commit that first shows the catalog, before the browser paints it.
    useLayoutEffect(() => {
      catalogShownWithWalkthrough.push(walkthrough().query() !== null)
    }, [])
    return <p>{CATALOG}</p>
  }
  function OpenProbe() {
    return <output aria-label={OPEN_PROBE}>{String(useWalkthroughOpen())}</output>
  }
  // Unmounting while a sync still reads the database logs errors from the closed database.
  let busy = true
  function SyncProbe() {
    const sync = useSyncStatus()
    const transfer = useTransferStatus()
    busy = sync === 'syncing' || transfer === 'transferring'
    return null
  }
  render(
    <AnalyticsProvider client={recordingAnalytics()}>
      <AuthProvider value={session}>
        <DbContext.Provider value={openTestDb()}>
          <NewAccountProvider now={() => NOW}>
            <NewAccountSyncProvider>
              <SyncProbe />
              <WalkthroughGate>
                <Catalog />
                <OpenProbe />
              </WalkthroughGate>
            </NewAccountSyncProvider>
          </NewAccountProvider>
        </DbContext.Provider>
      </AuthProvider>
    </AnalyticsProvider>,
  )
  return {
    catalogShownWithWalkthrough,
    /** Waits for the sync the mount started, which must end before the database closes. */
    syncSettled: () => pollStill(() => busy).toBe(false),
  }
}

const splash = () => page.getByRole('status', { name: SPLASH_LABEL })
const openProbe = () => page.getByLabelText(OPEN_PROBE)
const catalog = () => page.getByText(CATALOG)
const walkthrough = () => page.getByRole('dialog', { name: WALKTHROUGH_LABEL })

describe('WalkthroughGate', () => {
  it('shows the splash, then the walkthrough, for a new account', async () => {
    const api = heldApi()
    const gate = renderGate({ createdAt: new Date(NOW) })
    await elementStill(splash()).toBeInTheDocument()
    await api.answer('free')
    await elementStill(walkthrough()).toBeInTheDocument()
    await elementStill(catalog()).toBeInTheDocument()
    expect(gate.catalogShownWithWalkthrough).toEqual([true])
    await gate.syncSettled()
  })

  it('opens the catalog with no walkthrough for an old account on an empty database', async () => {
    const api = heldApi()
    const gate = renderGate({ createdAt: new Date(NOW - THIRTY_DAYS_MS) })
    await elementStill(catalog()).toBeInTheDocument()
    await api.answer('free')
    await gate.syncSettled()
    await elementStill(walkthrough()).not.toBeInTheDocument()
    expect(isWalkthroughPending(testSession.userId)).toBe(false)
  })

  it('opens the catalog with no walkthrough when a recent account was not created by this answer', async () => {
    const api = heldApi()
    const gate = renderGate({ createdAt: new Date(NOW) })
    await elementStill(splash()).toBeInTheDocument()
    await api.answer(null)
    await elementStill(catalog()).toBeInTheDocument()
    await gate.syncSettled()
    await elementStill(walkthrough()).not.toBeInTheDocument()
    expect(isWalkthroughPending(testSession.userId)).toBe(false)
  })

  it('releases the splash after the hold cap when the API never answers', async () => {
    const api = heldApi()
    const gate = renderGate({ createdAt: new Date(NOW) })
    await elementStill(splash()).toBeInTheDocument()
    await act(async () => vi.advanceTimersByTime(NEW_ACCOUNT_HOLD_MS))
    await elementStill(catalog()).toBeInTheDocument()
    await elementStill(walkthrough()).not.toBeInTheDocument()
    // Answered only so the sync ends before the database closes.
    await api.answer(null)
    await gate.syncSettled()
  })

  it('opens the walkthrough over the catalog when the answer arrives after the cap', async () => {
    const api = heldApi()
    const gate = renderGate({ createdAt: new Date(NOW) })
    await elementStill(splash()).toBeInTheDocument()
    await act(async () => vi.advanceTimersByTime(NEW_ACCOUNT_HOLD_MS))
    await elementStill(catalog()).toBeInTheDocument()
    await api.answer('free')
    await elementStill(walkthrough()).toBeInTheDocument()
    await elementStill(catalog()).toBeInTheDocument()
    await gate.syncSettled()
  })

  it('shows no walkthrough to another user', async () => {
    onTestFinished(() => clearWalkthroughPending('user_other'))
    markWalkthroughPending('user_other')
    const api = heldApi()
    const gate = renderGate({ createdAt: new Date(NOW - THIRTY_DAYS_MS) })
    await elementStill(catalog()).toBeInTheDocument()
    await api.answer(null)
    await gate.syncSettled()
    await elementStill(walkthrough()).not.toBeInTheDocument()
  })

  it('tells the app the walkthrough is open until it closes', async () => {
    const api = heldApi()
    const gate = renderGate({ createdAt: new Date(NOW) })
    await api.answer('free')
    await elementStill(walkthrough()).toBeInTheDocument()
    await elementStill(openProbe()).toHaveTextContent('true')
    await page.getByRole('button', { name: SKIP }).click()
    await elementStill(openProbe()).toHaveTextContent('false')
    await gate.syncSettled()
  })
})
