import { useEffect, useState, type ReactNode } from 'react'
import { useAnalytics } from '../usage/AnalyticsProvider'
import { WHY_ACCOUNT_LINK } from '../auth/links'
import { Button } from '../ui/Button'
import { Mark } from '../ui/Mark'
import { AccountReasonSheet } from './welcome/AccountReasonSheet'

/**
 * One centered column at every width: the mark, the notice, the form, the reason, then the link
 * to why an account is needed. Sign-in and sign-up share it, so moving between them keeps the
 * page still.
 */
export function AuthLayout({
  notice,
  form,
  reason,
}: {
  notice?: ReactNode
  form: ReactNode
  /** Shown under the form; sign-up omits it because Clerk's subtitle carries it. */
  reason?: string
}) {
  const analytics = useAnalytics()
  useEffect(() => {
    // A session that ended without signing out leaves analytics identified as its user.
    analytics.anonymize()
    analytics.screen('welcome')
  }, [analytics])
  const [whyOpen, setWhyOpen] = useState(false)
  return (
    <main className="flex min-h-dvh items-center justify-center p-4">
      <div className="flex w-full flex-col items-center gap-4">
        <Mark className="h-18" />
        {notice}
        {form}
        {reason ? (
          <p className="t-body text-secondary max-w-auth m-0 text-center">{reason}</p>
        ) : null}
        <Button
          label={WHY_ACCOUNT_LINK}
          onPress={() => {
            analytics.send('account_reason_opened', {})
            setWhyOpen(true)
          }}
        />
      </div>
      <AccountReasonSheet isOpen={whyOpen} onOpenChange={setWhyOpen} />
    </main>
  )
}
