import { useAuth, useUser } from '@clerk/react'
import * as Sentry from '@sentry/react'
import { useLiveQuery } from 'dexie-react-hooks'
import { useEffect, useRef, useState } from 'react'
import { useAuthSession } from '../../auth/AuthContext'
import type { PaidSource } from '../../billing/plan'
import { usePlanOrUnknown } from '../../billing/usePlan'
import { useDb } from '../../db/DbProvider'
import { listAudioOnDevice, type LocalOnlyItem } from '../../db/unsentWork'
import { useSyncEngine } from '../../sync/SyncProvider'
import { SOMETHING_WENT_WRONG, useAction } from '../../ui/useAction'
import { untracked, type TrackWork } from '../../ui/useWorking'
import { useResetOnChange } from '../../ui/useResetOnChange'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { exportLocalFiles } from '../account/exportLocalFiles'
import { APP_STORE_SUBSCRIPTIONS_URL } from '../plan/planCopy'
import {
  hasAppleAccount,
  loadAppleAuth,
  onAppleOrigin,
  startAppleConfirmation,
  type AppleIDAuth,
} from './appleSignIn'
import {
  confirmMatches,
  countAccountData,
  deleteAccountAndForget,
  deleteOutcomeUnknown,
} from './deleteAccount'
import {
  APPLE_SUBSCRIPTION_LINE,
  DELETE_FAILED,
  DELETE_UNCONFIRMED,
  SETTINGS_LINE,
  STRIPE_SUBSCRIPTION_LINE,
} from './deleteAccountCopy'
import { formatCount } from '../../text/format'

/** What deleting does to a subscription, and where an App Store subscriber cancels it. */
export interface SubscriptionNote {
  line: string
  link: string | null
}

/** What deleting does to each kind of paid subscription, and where to cancel one it leaves. */
const SUBSCRIPTIONS: Record<PaidSource, SubscriptionNote> = {
  stripe: { line: STRIPE_SUBSCRIPTION_LINE, link: null },
  apple: { line: APPLE_SUBSCRIPTION_LINE, link: APP_STORE_SUBSCRIPTIONS_URL },
}

/** One count line, or none for a zero count. */
function countLine(count: number, singular: string, plural: string): string | null {
  if (count <= 0) return null
  return `${formatCount(count)} ${count === 1 ? singular : plural}`
}

function linesFor(counts: { tunes: number; lists: number; recordings: number }): string[] {
  return [
    countLine(counts.tunes, 'tune', 'tunes'),
    countLine(counts.lists, 'list', 'lists'),
    countLine(counts.recordings, 'recording and its audio', 'recordings and their audio'),
    SETTINGS_LINE,
  ].filter((line): line is string => line !== null)
}

export interface DeleteAccount {
  text: string
  /** Also drops the last refusal, which no longer speaks to what is typed. */
  setText: (text: string) => void
  /** What is about to be lost, or null unless the counts are known, so it never understates. */
  countLines: string[] | null
  /** The recordings and scans whose audio or image is on this device, which the delete removes. */
  itemsOnDevice: LocalOnlyItem[]
  /** Set when the list could not be read, so an empty list never hides what is here. */
  itemsOnDeviceError: string | null
  /** Downloads an export of what is on this device, before the delete removes it. */
  exportItemsOnDevice: () => Promise<void>
  /** Why the last export failed, or null. */
  exportError: string | null
  /** True until the local counts have been read or have failed to read. */
  loading: boolean
  /** True when deleting first asks Apple to confirm, so the API can revoke Sign in with Apple. */
  showsAppleLine: boolean
  /** False while Apple's script is still loading for an account that asks Apple. */
  appleReady: boolean
  /** What happens to each subscription still billing the account. */
  subscriptions: SubscriptionNote[]
  confirmed: boolean
  /**
   * Does nothing until the confirmation text matches and the counts and Apple's script have
   * settled. Cancelling Apple's popup stops the delete; any other Apple failure deletes without
   * revoking, so an account can always be deleted. The delete goes to `track` after Apple's
   * answer.
   */
  run: (track?: TrackWork) => void
  error: string | null
  pending: boolean
  /** True once the sheet should close: after Cancel, or after the account is gone. */
  closing: boolean
  close: () => void
}

/**
 * The last stop before an account and everything in it, on every device, is gone for good.
 * Opening resets the form; a failure keeps what was typed so a retry needs no retyping.
 */
export function useDeleteAccount(open: boolean): DeleteAccount {
  const db = useDb()
  const { userId } = useAuthSession()
  const { signOut } = useAuth()
  const { user } = useUser()
  const engine = useSyncEngine()
  const analytics = useAnalytics()
  const { paidSources } = usePlanOrUnknown()
  const subscriptions = paidSources.map((source) => SUBSCRIPTIONS[source])
  const { error, pending, attempt, clear } = useAction()
  const exportAction = useAction()
  const [text, setText] = useState('')
  const [closing, setClosing] = useState(false)
  // Set once the account is deleted or the sheet is closed. Read by `close`, which a second
  // call in the same tick reaches before `closing` renders.
  const settledRef = useRef(false)
  // Undefined while loading; null when the local count could not be read, which must not
  // block a musician from deleting an account whose copy on this device is broken.
  const counts = useLiveQuery(
    () => (open ? countAccountData(db).catch(() => null) : undefined),
    [db, open],
  )
  const loading = counts === undefined
  // Null when the list could not be read. The delete stays open, as with the counts, but the
  // sheet says the list failed rather than show none.
  const itemsOnDevice = useLiveQuery(
    () =>
      open
        ? listAudioOnDevice(db).catch((error: unknown) => {
            Sentry.captureException(error)
            return null
          })
        : [],
    [db, open],
  )
  const asksApple = open && onAppleOrigin() && hasAppleAccount(user)
  // Undefined while loading, null once it failed. Loaded ahead of the press, because a browser
  // allows Apple's popup only from inside the click.
  const [appleAuth, setAppleAuth] = useState<AppleIDAuth | null | undefined>(undefined)
  const appleReady = !asksApple || appleAuth !== undefined

  useEffect(() => {
    if (!asksApple) return
    let live = true
    loadAppleAuth().then(
      (auth) => live && setAppleAuth(auth),
      () => live && setAppleAuth(null),
    )
    return () => {
      live = false
    }
  }, [asksApple])

  useResetOnChange(open, () => {
    if (!open) return
    setText('')
    setClosing(false)
    clear()
    exportAction.clear()
  })

  useEffect(() => {
    if (!open) return
    settledRef.current = false
    analytics.send('account_deletion_started', {})
  }, [open, analytics])

  const confirmed = confirmMatches(text)

  const run = (track: TrackWork = untracked) => {
    if (!confirmed || pending || loading || !appleReady) return
    const confirmation = asksApple ? startAppleConfirmation(appleAuth ?? null) : null
    let cancelled = false
    void attempt(
      async () => {
        const answer = await confirmation
        if (answer === 'cancelled') {
          cancelled = true
          return
        }
        await track(
          deleteAccountAndForget({
            db,
            userId,
            engine,
            signOut: () => signOut(),
            analytics,
            appleAuthorizationCode: typeof answer === 'object' && answer ? answer.code : undefined,
          }).catch((cause: unknown) => {
            throw new Error(deleteOutcomeUnknown(cause) ? DELETE_UNCONFIRMED : DELETE_FAILED, {
              cause,
            })
          }),
        )
      },
      () => {
        if (cancelled) return
        settledRef.current = true
        setClosing(true)
      },
    )
  }

  return {
    text,
    setText: (next) => {
      setText(next)
      clear()
    },
    countLines: counts ? linesFor(counts) : null,
    itemsOnDevice: itemsOnDevice ?? [],
    itemsOnDeviceError: itemsOnDevice === null ? SOMETHING_WENT_WRONG : null,
    exportItemsOnDevice: () => exportAction.attempt(() => exportLocalFiles(db, userId)),
    exportError: exportAction.error,
    loading,
    showsAppleLine: asksApple,
    appleReady,
    subscriptions,
    confirmed,
    run,
    error,
    pending,
    closing,
    close: () => {
      if (!settledRef.current) analytics.send('account_deletion_cancelled', {})
      settledRef.current = true
      setClosing(true)
    },
  }
}
