import { useCallback, useEffect } from 'react'
import { useLatest } from '../../ui/useLatest'

/** Marks the history entry the walkthrough adds, with the page load that added it. */
export const WALKTHROUGH_ENTRY_MARK = 'crosstuneWalkthrough'

// The mark's value names the page load that pushed the entry. After a reload the marked entry is
// current, but the one before it belongs to the earlier page load, and going back to it would
// load the page again. So a page load unmarks an inherited entry and pushes one of its own.
const PAGE_LOAD_ID = crypto.randomUUID()

function entryMark(): unknown {
  const state: unknown = history.state
  return typeof state === 'object' && state !== null && WALKTHROUGH_ENTRY_MARK in state
    ? (state as Record<string, unknown>)[WALKTHROUGH_ENTRY_MARK]
    : undefined
}

const onOwnEntry = (): boolean => entryMark() === PAGE_LOAD_ID

// A `history.back()` this module started has not finished yet. Until it does, `history.state`
// still reads the entry being left, so nothing may push, go back again, or take its popstate
// for a Back press.
let leavingEntry = false
const afterLeaving: (() => void)[] = []
const backListeners = new Set<() => void>()

function onPopState() {
  if (leavingEntry) {
    leavingEntry = false
    for (const run of afterLeaving.splice(0)) run()
  } else if (!onOwnEntry()) {
    for (const listener of [...backListeners]) listener()
  }
  syncPopStateListener()
}

// Listens only while a hook is mounted or a move it started is still on its way.
let listening = false
function syncPopStateListener() {
  const needed = leavingEntry || backListeners.size > 0
  if (needed === listening) return
  listening = needed
  if (needed) window.addEventListener('popstate', onPopState)
  else window.removeEventListener('popstate', onPopState)
}

/** Go back off the entry this page load added. Checked now, so it never goes back past the entry. */
function leaveOwnEntry() {
  if (leavingEntry || !onOwnEntry()) return
  leavingEntry = true
  syncPopStateListener()
  history.back()
}

/** The entry's state as it was before the mark, null when the mark was all it held. */
function withoutMark(state: Record<string, unknown>): Record<string, unknown> | null {
  const rest = Object.fromEntries(
    Object.entries(state).filter(([key]) => key !== WALKTHROUGH_ENTRY_MARK),
  )
  return Object.keys(rest).length > 0 ? rest : null
}

/** Run `fn` once the current entry is settled: now, or after a move off ours finishes. */
function whenSettled(fn: () => void) {
  if (leavingEntry) afterLeaving.push(fn)
  else fn()
}

// An unmount leaves the entry on the next microtask, so StrictMode's unmount and remount in one
// commit keep it.
let pendingLeave: { cancelled: boolean } | null = null

/**
 * Hold one browser history entry while mounted, at the same URL, so the browser's Back button
 * calls `onBack` instead of moving the page under an overlay. Unmounting takes the entry off.
 * Returns `release`, which an overlay calls as it closes another way, to take it off at once.
 */
export function useBrowserBackEntry(onBack: () => void): () => void {
  const onBackRef = useLatest(onBack)

  useEffect(() => {
    if (pendingLeave) pendingLeave.cancelled = true
    pendingLeave = null
    let mounted = true
    whenSettled(() => {
      if (!mounted || onOwnEntry()) return
      if (entryMark() !== undefined) history.replaceState(withoutMark(history.state), '')
      // The router's state stays in the entry, so the router reads both entries as one place.
      history.pushState({ ...(history.state ?? {}), [WALKTHROUGH_ENTRY_MARK]: PAGE_LOAD_ID }, '')
    })
    const listener = () => onBackRef.current()
    backListeners.add(listener)
    syncPopStateListener()
    return () => {
      mounted = false
      backListeners.delete(listener)
      syncPopStateListener()
      const leave = { cancelled: false }
      pendingLeave = leave
      queueMicrotask(() => {
        if (leave.cancelled) return
        pendingLeave = null
        leaveOwnEntry()
      })
    }
  }, [onBackRef])

  return useCallback(() => leaveOwnEntry(), [])
}
