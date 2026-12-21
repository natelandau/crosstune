import { useCallback, useEffect, useRef } from 'react'

/**
 * Makes a signal for a question that only applies while `active`, such as a selection's delete.
 * The signal aborts once `active` ends, which closes the question with no as its answer.
 */
export function useActiveSignal(active: boolean): () => AbortSignal {
  const asking = useRef<AbortController | null>(null)
  useEffect(() => {
    if (!active) asking.current?.abort()
  }, [active])
  return useCallback(() => {
    // Shared until it aborts: a double press asks twice, and the question shown is the first one.
    if (!asking.current || asking.current.signal.aborted) asking.current = new AbortController()
    return asking.current.signal
  }, [])
}
