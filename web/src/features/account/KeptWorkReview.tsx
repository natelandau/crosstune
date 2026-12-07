import { useEffect, useState } from 'react'
import { listWorkServerLacks } from '../../db/unsentWork'
import { useAction } from '../../ui/useAction'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { deleteConfirmedData } from '../settings/signOut'
import { DeleteKeptDataButton } from './DeleteKeptDataButton'
import { openAccountForReview, type ReviewedAccount } from './keptAccounts'
import { KeptDataScreen } from './KeptDataScreen'
import {
  DELETE_FROM_BROWSER,
  DELETE_KEPT_CONFIRM_BODY,
  DELETE_KEPT_CONFIRM_TITLE,
  KEPT_WORK_NOTICE,
  KEPT_WORK_REVIEW_TITLE,
} from './keptDataCopy'

/**
 * Review for the work signed-out accounts kept in this browser, opened from the sign-in screen.
 * A browser cannot tell who is at the keyboard, so it shows only how many recordings and scans
 * the server lacks across `userIds`, never titles or Export, and offers to delete them all.
 * `onDeleted` runs once they are gone; `onClose` leaves with everything kept.
 */
export function KeptWorkReview({
  userIds,
  onDeleted,
  onClose,
}: {
  userIds: readonly string[]
  onDeleted: () => void
  onClose: () => void
}) {
  const analytics = useAnalytics()
  const [accounts, setAccounts] = useState<ReviewedAccount[] | null>(null)
  const { error, attempt } = useAction()

  // A key, not the array, so a parent's new array for the same accounts never reopens them.
  const accountsKey = userIds.join(' ')

  useEffect(() => {
    let live = true
    let opened: ReviewedAccount[] = []
    void Promise.all(
      (accountsKey ? accountsKey.split(' ') : []).map((userId) =>
        openAccountForReview(userId, listWorkServerLacks),
      ),
    ).then((results) => {
      opened = results.filter((result) => result !== null)
      if (live) setAccounts(opened)
      else opened.forEach(({ db }) => db.close())
    })
    return () => {
      live = false
      opened.forEach(({ db }) => db.close())
    }
  }, [accountsKey])

  if (!accounts) return null
  const items = accounts.flatMap((account) => account.items)

  const deleteAll = () =>
    attempt(async () => {
      for (const { db, userId } of accounts) {
        await deleteConfirmedData({ db, userId, analytics })
      }
    }, onDeleted)

  return (
    <KeptDataScreen
      title={KEPT_WORK_REVIEW_TITLE}
      body={KEPT_WORK_NOTICE}
      countedItems={items}
      error={error}
      onClose={onClose}
      actions={
        <DeleteKeptDataButton
          label={DELETE_FROM_BROWSER}
          confirmTitle={DELETE_KEPT_CONFIRM_TITLE}
          confirmMessage={DELETE_KEPT_CONFIRM_BODY}
          onDelete={deleteAll}
        />
      }
    />
  )
}
