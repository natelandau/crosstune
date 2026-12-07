import { SignIn as ClerkSignIn } from '@clerk/react'
import { useMemo, useState } from 'react'
import { SIGN_UP_PATH, WELCOME_REASON } from '../auth/links'
import { accountDeletedHere } from '../auth/session'
import { AccountDeletedScreen } from '../features/account/AccountDeletedScreen'
import { KeptWorkReview } from '../features/account/KeptWorkReview'
import { DELETED_ACCOUNT_NOTICE, KEPT_WORK_NOTICE, REVIEW } from '../features/account/keptDataCopy'
import { useKeptAccounts } from '../features/account/useKeptAccounts'
import { Button } from '../ui/Button'
import { AuthLayout } from './AuthLayout'
import { APPEARANCE } from './clerkAppearance'

/**
 * `staleSession` withholds the form, which would redirect while Clerk still holds a session.
 * Kept accounts show as one unnamed notice whose Review leads to the account-deleted screen for
 * a deleted account first, else to a count of every other kept account's work.
 */
export function SignIn({ staleSession }: { staleSession: boolean }) {
  const { accounts, refresh } = useKeptAccounts()
  const [reviewing, setReviewing] = useState(false)
  const deleted = accounts.find((account) => account.deleted)
  const keptIds = useMemo(
    () => accounts.filter((account) => !account.deleted).map((account) => account.userId),
    [accounts],
  )
  const endReview = () => {
    setReviewing(false)
    refresh()
  }

  if (reviewing && deleted) {
    return (
      <AccountDeletedScreen
        key={deleted.userId}
        userId={deleted.userId}
        showTitles={accountDeletedHere() === deleted.userId}
        onDeleted={endReview}
        onClose={endReview}
      />
    )
  }
  if (reviewing && keptIds.length > 0) {
    return <KeptWorkReview userIds={keptIds} onDeleted={endReview} onClose={endReview} />
  }
  return (
    <AuthLayout
      reason={WELCOME_REASON}
      notice={
        accounts.length > 0 ? (
          <div className="max-w-auth flex flex-col items-center gap-2 text-center">
            <p className="t-body text-secondary m-0">
              {deleted ? DELETED_ACCOUNT_NOTICE : KEPT_WORK_NOTICE}
            </p>
            <Button label={REVIEW} variant="secondary" onPress={() => setReviewing(true)} />
          </div>
        ) : undefined
      }
      form={
        staleSession ? null : (
          <ClerkSignIn routing="hash" signUpUrl={SIGN_UP_PATH} appearance={APPEARANCE} />
        )
      }
    />
  )
}
