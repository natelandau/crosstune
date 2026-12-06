import { useAuth } from '@clerk/react'
import { AnalyticsIdentity } from '../usage/AnalyticsIdentity'
import { useAuthSession } from '../auth/AuthContext'
import { DbProvider } from '../db/DbProvider'
import { useCloseOnSignOutElsewhere } from '../features/settings/useCloseOnSignOutElsewhere'
import { useForgetAccountDeletedElsewhere } from '../features/settings/useForgetAccountDeletedElsewhere'
import {
  NewAccountProvider,
  NewAccountSyncProvider,
} from '../features/walkthrough/NewAccountProvider'
import { TipProvider } from '../features/tips/TipProvider'
import { WalkthroughGate } from '../features/walkthrough/WalkthroughGate'
import { App } from './App'
import type { AppRouter } from './router'

export function AppData({ router }: { router: AppRouter }) {
  const { userId } = useAuthSession()
  return (
    <DbProvider userId={userId}>
      <AnalyticsIdentity />
      <NewAccountProvider>
        <NewAccountSyncProvider>
          <ForgetAccountDeletedElsewhere />
          <CloseOnSignOutElsewhere />
          <WalkthroughGate>
            <TipProvider userId={userId}>
              <App router={router} />
            </TipProvider>
          </WalkthroughGate>
        </NewAccountSyncProvider>
      </NewAccountProvider>
    </DbProvider>
  )
}

function ForgetAccountDeletedElsewhere() {
  useForgetAccountDeletedElsewhere(useAuth().signOut)
  return null
}

function CloseOnSignOutElsewhere() {
  useCloseOnSignOutElsewhere()
  return null
}
