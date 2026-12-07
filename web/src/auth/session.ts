import { onOtherTabWrite, readStored, writeStored } from '../platform/storage'

const KEY = 'crosstune.lastUserId'

/** Blocked storage drops the write: the app still works, it just cannot open offline. */
export function rememberUser(userId: string): void {
  writeStored(KEY, userId)
}

export function rememberedUser(): string | null {
  return readStored(KEY)
}

export function forgetUser(): void {
  writeStored(KEY, null)
}

/** True once this device stops remembering `userId`, as every sign-out on it makes it. */
export function isForgotten(userId: string): boolean {
  return rememberedUser() !== userId
}

/** Runs `onForget` when another tab stops remembering `userId`. Returns the teardown. */
export function onForgottenElsewhere(userId: string, onForget: () => void): () => void {
  return onOtherTabWrite([KEY], () => {
    if (isForgotten(userId)) onForget()
  })
}

const ACCOUNT_DELETED_HERE_KEY = 'crosstune.accountDeletedHere'
const deletedHereListeners = new Set<() => void>()

/**
 * Marks that this browser session found `userId`'s account deleted while signed in to it, so the
 * account-deleted screen shows that account's titles and Export. Session storage only: a later
 * browser session cannot tell who is at the keyboard, so it never sees them.
 */
export function markAccountDeletedHere(userId: string): void {
  writeStored(ACCOUNT_DELETED_HERE_KEY, userId, 'session')
  for (const listener of deletedHereListeners) listener()
}

/** The account this browser session found deleted, or null. */
export function accountDeletedHere(): string | null {
  return readStored(ACCOUNT_DELETED_HERE_KEY, 'session')
}

export function clearAccountDeletedHere(): void {
  writeStored(ACCOUNT_DELETED_HERE_KEY, null, 'session')
  for (const listener of deletedHereListeners) listener()
}

export function subscribeAccountDeletedHere(listener: () => void): () => void {
  deletedHereListeners.add(listener)
  return () => {
    deletedHereListeners.delete(listener)
  }
}

const SIGNED_OUT_KEY = 'crosstune.signedOutUser'
const signOutListeners = new Set<() => void>()
// Mirrored in memory so the flag holds for this page even where storage is blocked; storage
// carries it across a reload.
let signedOutUser: string | null = readStored(SIGNED_OUT_KEY, 'session')

function setSignedOutUser(userId: string | null): void {
  signedOutUser = userId
  writeStored(SIGNED_OUT_KEY, userId, 'session')
  for (const listener of signOutListeners) listener()
}

/**
 * Treats this user as signed out on this device even while Clerk still holds a session for it,
 * so a sign-out that failed after the account was deleted never leaves the app open over a
 * deleted database.
 */
export function markSignedOutLocally(userId: string): void {
  setSignedOutUser(userId)
}

export function locallySignedOutUser(): string | null {
  return signedOutUser
}

export function clearLocalSignOut(): void {
  if (signedOutUser !== null) setSignedOutUser(null)
}

export function subscribeLocalSignOut(listener: () => void): () => void {
  signOutListeners.add(listener)
  return () => {
    signOutListeners.delete(listener)
  }
}
