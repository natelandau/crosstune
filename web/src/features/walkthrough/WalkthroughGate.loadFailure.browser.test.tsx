import { render } from '@testing-library/react'
import { expect, it, onTestFinished, vi } from 'vitest'
import { page } from 'vitest/browser'
import { AuthProvider } from '../../auth/AuthContext'
import { testSession } from '../../test/providers'
import { useWalkthroughOpen } from '../../ui/firstRunSignal'
import { NewAccountProvider } from './NewAccountProvider'
import {
  clearWalkthroughPending,
  isWalkthroughPending,
  markWalkthroughPending,
} from './pendingWalkthrough'
import { WalkthroughGate } from './WalkthroughGate'

// Its own file, since the mock and the gate's remembered load result last for the whole file.
vi.mock('./Walkthrough', () => {
  throw new Error('the walkthrough chunk failed to load')
})

function Catalog() {
  return <p>{useWalkthroughOpen() ? 'The catalog, waiting' : 'The catalog'}</p>
}

it('opens the catalog and keeps the walkthrough pending when its code fails to load', async () => {
  const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
  onTestFinished(() => clearWalkthroughPending(testSession.userId))
  markWalkthroughPending(testSession.userId)
  render(
    <AuthProvider value={{ ...testSession, createdAt: null }}>
      <NewAccountProvider>
        <WalkthroughGate>
          <Catalog />
        </WalkthroughGate>
      </NewAccountProvider>
    </AuthProvider>,
  )
  await expect.element(page.getByText('The catalog')).toBeVisible()
  await expect
    .poll(() => warn.mock.calls.some(([message]) => String(message).includes('walkthrough')))
    .toBe(true)
  await expect.element(page.getByRole('dialog')).not.toBeInTheDocument()
  expect(isWalkthroughPending(testSession.userId)).toBe(true)
})
