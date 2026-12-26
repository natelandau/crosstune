import * as Sentry from '@sentry/react'
import { useEffect, useState } from 'react'
import { accountDeletedHere, clearAccountDeletedHere } from '../../auth/session'
import { readAccountDeletedAt, saveAccountDeletedAt } from '../../db/meta'
import type { CrosstuneDb } from '../../db/schema'
import { listAudioOnDevice } from '../../db/unsentWork'
import { Button } from '../../ui/Button'
import { useAction } from '../../ui/useAction'
import { useLatest } from '../../ui/useLatest'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { deleteConfirmedData } from '../settings/signOut'
import { DeleteKeptDataButton } from './DeleteKeptDataButton'
import { exportLocalFiles } from './exportLocalFiles'
import { openAccountForReview, type ReviewedAccount } from './keptAccounts'
import { KeptDataScreen } from './KeptDataScreen'
import {
  ACCOUNT_DELETED_BODY_EMPTY,
  ACCOUNT_DELETED_BODY_WITH_LIST,
  ACCOUNT_DELETED_TITLE,
  DELETE_EVERYTHING_CONFIRM_BODY,
  DELETE_EVERYTHING_CONFIRM_TITLE,
  DELETE_EVERYTHING_FROM_DEVICE,
  DELETE_FROM_BROWSER,
  DELETE_KEPT_CONFIRM_TITLE,
  exportItemsLabel,
} from './keptDataCopy'
import { LocalOnlyItemList } from './LocalOnlyItemList'
import { formatCount } from '../../text/format'

/**
 * Whether `db` holds its account-deleted mark, writing it when missing. Without the mark, a
 * database with nothing unsent is on no list once the screen closes, and stays on the device.
 */
async function storeDeletedMark(db: CrosstuneDb): Promise<boolean> {
  try {
    if ((await readAccountDeletedAt(db)) === null) await saveAccountDeletedAt(db, new Date())
    return true
  } catch (error) {
    Sentry.captureException(error)
    return false
  }
}

/**
 * The screen a deleted account's kept data waits behind until the person chooses Delete.
 * `showTitles` is true only in the browser session that found the deletion while signed in;
 * anywhere else a browser cannot tell who is at the keyboard, so the screen shows a count and
 * no Export. `onDeleted` runs once the database is gone, after Delete or because it already was.
 * `onClose` leaves the screen with everything kept, offered only once the database holds its
 * deleted mark, so a closed screen always leaves the account listed.
 */
export function AccountDeletedScreen({
  userId,
  showTitles,
  onDeleted,
  onClose,
}: {
  userId: string
  showTitles: boolean
  onDeleted?: () => void
  onClose: () => void
}) {
  const analytics = useAnalytics()
  const [account, setAccount] = useState<ReviewedAccount | null | undefined>(undefined)
  const [markStored, setMarkStored] = useState(false)
  const { error, attempt } = useAction()

  const finish = () => {
    if (accountDeletedHere() === userId) clearAccountDeletedHere()
    onDeleted?.()
  }
  const finishRef = useLatest(finish)

  useEffect(() => {
    let live = true
    let opened: CrosstuneDb | null = null
    void openAccountForReview(userId, listAudioOnDevice).then(async (result) => {
      opened = result?.db ?? null
      if (!live) return opened?.close()
      if (!result) return finishRef.current()
      // A newer build's database is always kept and listed, mark or not.
      const stored = result.writtenByNewerBuild || (await storeDeletedMark(result.db))
      if (!live) return
      setAccount(result)
      setMarkStored(stored)
    })
    return () => {
      live = false
      opened?.close()
    }
  }, [userId, finishRef])

  if (!account) return null
  const { db, items } = account
  const listed = showTitles && items.length > 0

  const deleteEverything = () =>
    attempt(() => deleteConfirmedData({ db, userId, analytics }), finish)

  return (
    <KeptDataScreen
      title={ACCOUNT_DELETED_TITLE}
      body={listed ? ACCOUNT_DELETED_BODY_WITH_LIST : ACCOUNT_DELETED_BODY_EMPTY}
      list={listed && <LocalOnlyItemList items={items} />}
      countedItems={showTitles ? [] : items}
      error={error}
      onClose={markStored ? onClose : undefined}
      actions={
        <div className="flex flex-wrap justify-center gap-3">
          {listed && (
            <Button
              label={exportItemsLabel(items.length, formatCount(items.length))}
              variant="secondary"
              onPress={() => attempt(() => exportLocalFiles(db, userId))}
            />
          )}
          <DeleteKeptDataButton
            label={showTitles ? DELETE_EVERYTHING_FROM_DEVICE : DELETE_FROM_BROWSER}
            confirmTitle={showTitles ? DELETE_EVERYTHING_CONFIRM_TITLE : DELETE_KEPT_CONFIRM_TITLE}
            confirmMessage={DELETE_EVERYTHING_CONFIRM_BODY}
            onDelete={deleteEverything}
          />
        </div>
      }
    />
  )
}
