import { useCallback, useLayoutEffect, useState } from 'react'
import { useLatest } from './useLatest'

/**
 * One thing Escape can step back out of: an overlay, such as a sheet or a menu, or a screen
 * state, such as selection mode. Every overlay sits above every screen state.
 */
export interface BackEntry {
  layer: 'overlay' | 'screen'
  /** Whether an overlay hides the shell's controls. */
  coversShell: boolean
  /** The overlay is the player, so the player's keys still reach it; see `useOverlayClaim`. */
  keepsPlayerKeys: boolean
  /** Leaves a screen state. An overlay hears its own Escape, so it gives none. */
  back(): void
}

// Entries in the order they were registered, so the latest of a layer is the one on top.
let held: BackEntry[] = []
const listeners = new Set<() => void>()

function notify(): void {
  for (const listener of listeners) listener()
}

export function subscribeBackEntries(onChange: () => void): () => void {
  listeners.add(onChange)
  return () => listeners.delete(onChange)
}

/** The open entries, oldest first. */
export function readBackEntries(): BackEntry[] {
  return held
}

export interface BackEntryOptions {
  layer: BackEntry['layer']
  /** Leaves the screen state on Escape, while no overlay is open and it is the newest. */
  back?: () => void
  coversShell?: boolean
  keepsPlayerKeys?: boolean
}

/**
 * Holds an entry on the app's back stack while `active`. Returns whether it is the latest entry
 * of its layer still held. `coversShell` and `keepsPlayerKeys` keep their first value.
 */
export function useBackEntry(
  { layer, back, coversShell = false, keepsPlayerKeys = false }: BackEntryOptions,
  active = true,
): () => boolean {
  const backRef = useLatest(back)
  const [entry] = useState<BackEntry>(() => ({
    layer,
    keepsPlayerKeys,
    coversShell,
    back: () => backRef.current?.(),
  }))

  // Layout effects, so an entry comes and goes in the commit that shows or removes its overlay.
  // A passive effect can run a task later, and a key listener reading the stack in that gap
  // would find a closed overlay still on top.
  useLayoutEffect(() => {
    if (!active) return
    held = [...held, entry]
    notify()
    return () => {
      held = held.filter((other) => other !== entry)
      notify()
    }
  }, [active, entry])

  return useCallback(
    () => held.includes(entry) && held.findLast((other) => other.layer === entry.layer) === entry,
    [entry],
  )
}

/** Forgets every entry, so no test inherits one another test left behind. */
export function resetBackEntriesForTest(): void {
  held = []
  notify()
}
