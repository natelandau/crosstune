import { createStoredFlag } from '../../platform/storage'

const pending = createStoredFlag('crosstune.walkthroughPending.')

/** Remember that a user's first-run walkthrough has not been shown yet. */
export function markWalkthroughPending(userId: string): void {
  pending.set(userId)
}

/** Forget the pending walkthrough once it is shown or skipped. */
export function clearWalkthroughPending(userId: string): void {
  pending.clear(userId)
}

/** Report whether a user's walkthrough is waiting to be shown. False when storage is unavailable. */
export function isWalkthroughPending(userId: string): boolean {
  return pending.isSet(userId)
}

/** Listen for marks and clears made in this tab. Returns the unsubscribe function. */
export function subscribeWalkthroughPending(listener: () => void): () => void {
  return pending.subscribe(listener)
}
