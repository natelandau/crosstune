/** How far Clerk's creation time may sit from the client clock for an account to count as new. */
const NEW_ACCOUNT_WINDOW_MS = 10 * 60_000

/**
 * Report whether a Clerk account was created within the window of `now` (epoch milliseconds).
 * Either side counts: a client clock that runs behind Clerk's puts the creation time in the
 * future, and that must not hide the walkthrough from a new account.
 */
export function isNewClerkAccount(createdAt: Date | null, now: number): boolean {
  if (createdAt === null) return false
  return Math.abs(now - createdAt.getTime()) <= NEW_ACCOUNT_WINDOW_MS
}
