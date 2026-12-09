const CLERK_TEST_TAG = '+clerk_test'

/**
 * Tell whether `email` is a Clerk test address, so analytics can mark the person as a test
 * account. Clerk treats any address whose local part contains `+clerk_test` as one, on any domain.
 */
export function isTestAccountEmail(email: string): boolean {
  const at = email.lastIndexOf('@')
  if (at <= 0) return false
  return email.slice(0, at).toLowerCase().includes(CLERK_TEST_TAG)
}
