// The precached entry that every navigation falls back to.
export const APP_SHELL = 'index.html'

// Paths that never fall back to the shell: the API, which is never served from cache, and the
// license file, which the precache leaves out.
export const NAVIGATION_DENYLIST: RegExp[] = [/^\/v1\//, /^\/licenses\.txt(\?|$)/]
