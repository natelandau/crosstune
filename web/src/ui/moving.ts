/** A value that changes outside React: read it with `get` whenever `subscribe` calls back. */
export interface Moving<T> {
  get: () => T
  subscribe: (fn: () => void) => () => void
}
