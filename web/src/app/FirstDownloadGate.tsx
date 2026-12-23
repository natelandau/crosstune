import { useLiveQuery } from 'dexie-react-hooks'
import { AnimatePresence, motion, useIsPresent } from 'motion/react'
import { useEffect, useState, type ReactNode } from 'react'
import { useDb } from '../db/DbProvider'
import { isFirstPullPending } from '../db/firstPull'
import { getPullCursor } from '../db/meta'
import { TRY_AGAIN } from '../features/recordings/export/exportCopy'
import { ACCOUNT_OFFLINE, SIGN_OUT } from '../features/settings/settingsCopy'
import { useAccountSettings } from '../features/settings/useAccountSettings'
import { useOnline, useSyncEngine } from '../sync/SyncProvider'
import { DURATION, EASE, FIRST_DOWNLOAD_WAIT } from '../theme/motion'
import { Button } from '../ui/Button'
import { ErrorLine } from '../ui/ErrorLine'
import { LOAD_FAILED_BODY, LOAD_FAILED_TITLE, LOADING_TUNES } from './firstDownloadCopy'
import { Splash } from './Splash'
import { useSplashHold } from './useSplashHold'

/**
 * Keep the loading screen up until this device holds the account's first full copy, so nobody
 * meets an empty catalog or a sync error while it arrives. A device that already holds one opens
 * as soon as the splash has shown long enough, connected or not. Once open, it stays open.
 */
export function FirstDownloadGate({ children }: { children: ReactNode }) {
  const db = useDb()
  const [open, setOpen] = useState(false)
  const pending = useLiveQuery(
    () =>
      // Watches nothing once open, since the answer no longer matters.
      open ||
      isFirstPullPending(db).catch((error: unknown) => {
        // The screens read the same database and say what is wrong with it.
        console.warn('first download: could not read the local database', error)
        return false
      }),
    [db, open],
  )
  const held = useSplashHold(!open && pending !== false)
  if (!held && !open) setOpen(true)
  return (
    <>
      {open && children}
      <AnimatePresence>
        {!open && <FirstDownloadScreen key="waiting" downloading={pending === true} />}
      </AnimatePresence>
    </>
  )
}

/**
 * Covers the app, then fades to show it. While it fades, the app under it takes all input. Only a
 * device that is `downloading` needs a connection.
 */
function FirstDownloadScreen({ downloading }: { downloading: boolean }) {
  const isPresent = useIsPresent()
  const online = useOnline()
  const engine = useSyncEngine()
  const [attempt, setAttempt] = useState(0)
  const tryAgain = () => {
    setAttempt(attempt + 1)
    return engine.sync()
  }
  return (
    <motion.div
      className={`bg-page fixed inset-0 z-50 overflow-y-auto ${isPresent ? '' : 'pointer-events-none'}`}
      inert={!isPresent}
      exit={{ opacity: 0 }}
      transition={{ duration: DURATION.base, ease: EASE }}
    >
      {online || !downloading ? (
        <FirstDownloadWait key={attempt} onTryAgain={tryAgain} />
      ) : (
        <LoadFailed onTryAgain={tryAgain} />
      )}
    </motion.div>
  )
}

/**
 * One wait: the strings, then a line of text, then the message once no page has landed for too
 * long. A page that lands after the message brings the strings back.
 */
function FirstDownloadWait({ onTryAgain }: { onTryAgain: () => Promise<void> }) {
  const db = useDb()
  const cursor =
    useLiveQuery(
      () =>
        getPullCursor(db).catch((error: unknown) => {
          // No error boundary sits above the gate, so a throw here would leave a blank page.
          console.warn('first download: could not read the pull cursor', error)
          return 0
        }),
      [db],
    ) ?? 0
  const [slow, setSlow] = useState(false)
  const [stalledAt, setStalledAt] = useState<number | null>(null)
  useEffect(() => {
    const timer = setTimeout(() => setSlow(true), FIRST_DOWNLOAD_WAIT.slowMs)
    return () => clearTimeout(timer)
  }, [])
  useEffect(() => {
    const timer = setTimeout(() => setStalledAt(cursor), FIRST_DOWNLOAD_WAIT.failedMs)
    return () => clearTimeout(timer)
  }, [cursor])
  if (stalledAt === cursor) return <LoadFailed onTryAgain={onTryAgain} />
  return <Splash>{slow && LOADING_TUNES}</Splash>
}

function LoadFailed({ onTryAgain }: { onTryAgain: () => Promise<void> }) {
  const { signOut, offline, error } = useAccountSettings()
  const cannotSignOut = !useOnline() || offline
  return (
    <Splash playing={false}>
      <div className="max-w-auth flex flex-col items-center gap-2">
        <div role="alert" className="flex flex-col gap-2">
          <h1 className="t-heading m-0">{LOAD_FAILED_TITLE}</h1>
          <p className="t-secondary text-secondary m-0">{LOAD_FAILED_BODY}</p>
        </div>
        <div className="flex flex-col items-center gap-2 pt-3">
          <Button label={TRY_AGAIN} variant="primary" showDone={false} onPress={onTryAgain} />
          <Button
            label={SIGN_OUT}
            variant="text"
            isDisabled={cannotSignOut}
            description={cannotSignOut ? ACCOUNT_OFFLINE : undefined}
            showDone={false}
            onPress={signOut}
          />
        </div>
        <ErrorLine error={error} place="stack" />
      </div>
    </Splash>
  )
}
