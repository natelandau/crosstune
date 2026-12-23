import { useAuth } from '@clerk/react'
import { AnalyticsIdentity } from '../usage/AnalyticsIdentity'
import { useAuthSession } from '../auth/AuthContext'
import { DbProvider } from '../db/DbProvider'
import { useCloseOnSignOutElsewhere } from '../features/settings/useCloseOnSignOutElsewhere'
import { useAccountDeletedElsewhere } from '../features/settings/useAccountDeletedElsewhere'
import { NewAccountSyncProvider } from '../features/walkthrough/NewAccountSyncProvider'
import { TipProvider } from '../features/tips/TipProvider'
import { WalkthroughGate } from '../features/walkthrough/WalkthroughGate'
import { App } from './App'
import { FirstDownloadGate } from './FirstDownloadGate'
import type { AppRouter } from './router'
import { UpdateRequired } from './UpdateRequired'

export function AppData({ router }: { router: AppRouter }) {
  const { userId } = useAuthSession()
  return (
    <DbProvider userId={userId} whenNewer={<UpdateRequired />}>
      <AnalyticsIdentity />
      <NewAccountSyncProvider>
        <AccountDeletedElsewhere />
        <CloseOnSignOutElsewhere />
        <FirstDownloadGate>
          <WalkthroughGate>
            <TipProvider userId={userId}>
              <App router={router} />
            </TipProvider>
          </WalkthroughGate>
        </FirstDownloadGate>
      </NewAccountSyncProvider>
    </DbProvider>
  )
}

function AccountDeletedElsewhere() {
  useAccountDeletedElsewhere(useAuth().signOut)
  return null
}

function CloseOnSignOutElsewhere() {
  useCloseOnSignOutElsewhere()
  return null
}
