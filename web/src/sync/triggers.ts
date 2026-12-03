import { liveQuery } from 'dexie'
import { countUnsentChanges } from '../db/outbox'
import type { CrosstuneDb } from '../db/schema'
import { persistStorage } from '../platform/storage'
import type { SyncEngine } from './types'

// Long enough to fold a burst of edits into one push, short enough to feel immediate.
export const WRITE_DEBOUNCE_MS = 3000

// A recording usually clears Processing well within this window, so polling this often
// shows the result soon after it lands without hammering the server while it waits.
export const PROCESSING_POLL_MS = 15_000

const PROCESSING_STATES = ['uploaded', 'processing']

export interface TriggerOptions {
  target?: Window
  doc?: Document
  debounceMs?: number
  persist?: () => void
}

export function startSyncTriggers(
  engine: SyncEngine,
  db: CrosstuneDb,
  {
    target = window,
    doc = document,
    debounceMs = WRITE_DEBOUNCE_MS,
    persist = persistStorage,
  }: TriggerOptions = {},
): () => void {
  let askedToPersist = false
  let processing = false
  let pollTimer: ReturnType<typeof setInterval> | null = null

  function updatePolling() {
    const shouldPoll = processing && doc.visibilityState === 'visible'
    if (shouldPoll && !pollTimer) {
      pollTimer = setInterval(() => void engine.sync(), PROCESSING_POLL_MS)
    } else if (!shouldPoll && pollTimer) {
      clearInterval(pollTimer)
      pollTimer = null
    }
  }

  const onOnline = () => void engine.sync()
  const onVisibility = () => {
    if (doc.visibilityState === 'visible') void engine.sync()
    updatePolling()
  }
  target.addEventListener('online', onOnline)
  doc.addEventListener('visibilitychange', onVisibility)

  let timer: ReturnType<typeof setTimeout> | null = null
  const syncNow = () => {
    if (timer) clearTimeout(timer)
    timer = null
    void engine.sync()
  }
  // Events wait for a sync something else starts, so listening alone never wakes the server.
  // A push that settles a change while others stay queued also lands here, which sends a held
  // recording once the delete that makes its room is applied. A push that settles nothing writes
  // no entry, so held recordings alone never start another run.
  const subscription = liveQuery(() => countUnsentChanges(db)).subscribe({
    next(count) {
      if (count === 0) return
      // Unsent edits exist only on this device, so eviction would lose them.
      if (!askedToPersist) {
        askedToPersist = true
        persist()
      }
      if (timer) clearTimeout(timer)
      timer = setTimeout(syncNow, debounceMs)
    },
    error(error) {
      console.warn('sync: outbox watch failed', error)
    },
  })

  // A background upload needs the server row and an upload slot, so a freshly saved recording
  // syncs now instead of after the debounce. A backed-off retry has attempts above 0 and waits.
  let freshCaptures = 0
  const capturedSubscription = liveQuery(() =>
    db.recording_files
      .where('local_state')
      .equals('captured')
      .filter((f) => f.upload_attempts === 0)
      .count(),
  ).subscribe({
    next(count) {
      const rose = count > freshCaptures
      freshCaptures = count
      if (rose) syncNow()
    },
    error(error) {
      console.warn('sync: captured recordings watch failed', error)
    },
  })

  // A row sitting in Processing gets no pull of its own; only a poll notices it finished.
  const processingSubscription = liveQuery(() =>
    db.recordings
      .where('state')
      .anyOf(PROCESSING_STATES)
      .filter((r) => !r.deleted_at)
      .count(),
  ).subscribe({
    next(count) {
      processing = count > 0
      updatePolling()
    },
    error(error) {
      console.warn('sync: processing watch failed', error)
    },
  })

  void engine.sync()

  return () => {
    target.removeEventListener('online', onOnline)
    doc.removeEventListener('visibilitychange', onVisibility)
    subscription.unsubscribe()
    processingSubscription.unsubscribe()
    capturedSubscription.unsubscribe()
    if (timer) clearTimeout(timer)
    if (pollTimer) clearInterval(pollTimer)
  }
}
