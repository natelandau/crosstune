import { useCallback, useMemo, useRef, type ReactNode } from 'react'
import { PracticeHoldsContext, type HeldSettings, type PracticeHolds } from './practiceHolds'

/**
 * Holds what practice and the trim view play ahead of each recording's row, so the dock reads
 * the same values wherever practice shows.
 */
export function PracticeHoldsProvider({ children }: { children: ReactNode }) {
  // A ref map, so the dock reads a hold inside its effects without re-rendering.
  const heldSettings = useRef(new Map<string, HeldSettings>())
  const listeners = useRef(new Set<() => void>())
  const held = useCallback((id: string) => heldSettings.current.get(id) ?? null, [])
  const hold = useCallback((id: string, settings: HeldSettings | null) => {
    if (settings) heldSettings.current.set(id, settings)
    else if (!heldSettings.current.delete(id)) return
    for (const listener of listeners.current) listener()
  }, [])
  const subscribe = useCallback((listener: () => void) => {
    listeners.current.add(listener)
    return () => {
      listeners.current.delete(listener)
    }
  }, [])

  const value = useMemo<PracticeHolds>(() => ({ held, hold, subscribe }), [held, hold, subscribe])
  return <PracticeHoldsContext.Provider value={value}>{children}</PracticeHoldsContext.Provider>
}
