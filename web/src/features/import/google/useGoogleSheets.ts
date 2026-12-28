import { useEffect, useRef, useState } from 'react'
import { flushSync } from 'react-dom'
import { loadGoogleApis, type Google } from './googleApis'
import { askForAccess, googleSettings, pickSheet, readSheet, type SheetRead } from './googleSheets'

/** How long Google's answer can follow the return to this window. */
const ANSWER_GRACE_MS = 500

export interface GoogleSheets {
  /** True once Google's scripts have loaded, as its window must open within the click. */
  isLoaded: boolean
  hasFailedToLoad: boolean
  load: () => void
  /**
   * Let the person choose one of their sheets, and read it. Call it in a click. Abort `signal`
   * once they leave the import or choose again. `isAbandoned` says whether they left, after the
   * answer when a question of the import is on screen.
   */
  choose: (signal: AbortSignal, isAbandoned: () => Promise<boolean>) => Promise<SheetRead>
  /** The read of the chosen sheet, for the button that shows it. */
  read: Promise<void> | null
  /** True while Google's windows are open. The import must be hidden then, as it would cover them. */
  isAway: boolean
  /**
   * The same, as it is at the call. An import that is leaving the page can still be pressed and
   * shows an older `isAway`, so check this before a press changes anything.
   */
  isAwayNow: () => boolean
  /** Call once the hidden import has left the page. */
  onHidden: () => void
}

/** Run `onReturn` when the person comes back to this window and Google gives no answer. */
function watchReturn(onReturn: () => void): () => void {
  let timer: ReturnType<typeof setTimeout> | undefined
  const onFocus = () => {
    if (document.visibilityState === 'hidden') return
    clearTimeout(timer)
    timer = setTimeout(onReturn, ANSWER_GRACE_MS)
  }
  window.addEventListener('focus', onFocus)
  // A phone opens the window as a tab, and returning from one gives no focus event.
  document.addEventListener('visibilitychange', onFocus)
  return () => {
    clearTimeout(timer)
    window.removeEventListener('focus', onFocus)
    document.removeEventListener('visibilitychange', onFocus)
  }
}

/** Wait until a dialog that has left has given the focus back, which takes it a frame. */
const focusReturned = () =>
  new Promise<void>((resolve) =>
    requestAnimationFrame(() => requestAnimationFrame(() => resolve())),
  )

/** Google's part of an import. Its scripts load only once `isShown`. */
export function useGoogleSheets(isShown: boolean): GoogleSheets {
  const [google, setGoogle] = useState<Google | null>(null)
  const [hasFailed, setHasFailed] = useState(false)
  const [isAway, setIsAway] = useState(false)
  const [read, setRead] = useState<Promise<void> | null>(null)
  const isAwayRef = useRef(false)
  const isHiddenRef = useRef(false)
  const hiddenRef = useRef<() => void>(() => {})
  /** Counts the choices that were started, to know the last one. */
  const choices = useRef(0)

  const load = () => {
    loadGoogleApis().then(setGoogle, () => setHasFailed(true))
  }
  useEffect(() => {
    if (isShown && googleSettings()) load()
  }, [isShown])

  const hide = (): Promise<void> => {
    if (isHiddenRef.current) return Promise.resolve()
    isAwayRef.current = true
    setIsAway(true)
    return new Promise((resolve) => (hiddenRef.current = resolve))
  }
  const comeBack = () => {
    if (!isAwayRef.current) return
    isAwayRef.current = false
    isHiddenRef.current = false
    // At once, so hiding it again right after still makes it leave the page.
    flushSync(() => setIsAway(false))
  }

  const choose = async (
    signal: AbortSignal,
    isAbandoned: () => Promise<boolean>,
  ): Promise<SheetRead> => {
    const settings = googleSettings()
    if (!google || !settings || isAwayRef.current) return { kind: 'cancelled' }
    choices.current += 1
    const choice = choices.current
    try {
      // The window opens now, before the import has left, as browsers block one that opens later.
      const asked = askForAccess(google, settings, signal)
      const stopWatching = watchReturn(comeBack)
      void hide()
      const access = await asked.finally(stopWatching)
      if (access.kind !== 'given') return access
      // A person who returned early can have a question on screen, which the Picker would cover.
      if (await isAbandoned()) return { kind: 'cancelled' }
      // The Picker opens on this page, where the import would cover it and hold the focus.
      await hide()
      await focusReturned()
      if (signal.aborted) return { kind: 'cancelled' }
      const focused = document.activeElement
      const pick = await pickSheet(google, settings, access.token, signal)
      if (focused instanceof HTMLElement) focused.focus({ preventScroll: true })
      if (pick.kind !== 'picked') return pick
      comeBack()
      const reading = readSheet(pick.id, access.token, signal)
      setRead(reading.then(() => {}))
      return await reading
    } finally {
      // A choice that was given up can have a new one under way, with its own windows open. The
      // last one always brings the import back, however it ended.
      if (choices.current === choice) {
        setRead(null)
        comeBack()
      }
    }
  }

  return {
    isLoaded: google !== null,
    hasFailedToLoad: hasFailed && google === null,
    load: () => {
      setHasFailed(false)
      load()
    },
    choose,
    read,
    isAway,
    isAwayNow: () => isAwayRef.current,
    onHidden: () => {
      isHiddenRef.current = true
      hiddenRef.current()
    },
  }
}
