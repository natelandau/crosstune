import { useCallback, useEffect, useRef } from 'react'
import { NavigationType, useBlocker, type BlockerFunction } from 'react-router'
import { useLatest } from '../ui/useLatest'

interface BackGuard {
  /** Whether to stay on the page. `byApp` is a page leaving for its parent by walking back. */
  holds: (byApp: boolean) => boolean
  onHeld?: () => void
}

// Oldest first, so the last one to hold is the one on top.
let guards: BackGuard[] = []
let walkingBack = false

/** Marks the next step back as the app's own, such as a page whose tune was deleted. */
export function markWalkingBack(): void {
  walkingBack = true
}

/**
 * Keeps the page when the browser's Back or Forward would leave it, while `holds` answers true,
 * and runs `onHeld` in its place. Following a link is never held. A step to a page outside the
 * app cannot be held.
 */
export function useBackGuard({ holds, onHeld }: BackGuard): void {
  const holdsRef = useLatest(holds)
  const onHeldRef = useLatest(onHeld)
  useEffect(() => {
    const guard: BackGuard = {
      holds: (byApp) => holdsRef.current(byApp),
      onHeld: () => onHeldRef.current?.(),
    }
    guards = [...guards, guard]
    return () => {
      guards = guards.filter((other) => other !== guard)
    }
  }, [holdsRef, onHeldRef])
}

/**
 * Asks the guards about every step back. Mount it once, inside the router: a router asks only
 * one blocker, so every screen that holds Back does it with `useBackGuard`.
 */
export function BackBlocker() {
  const held = useRef<BackGuard | undefined>(undefined)
  const shouldBlock = useCallback<BlockerFunction>(({ historyAction }) => {
    if (historyAction !== NavigationType.Pop) return false
    const byApp = walkingBack
    walkingBack = false
    held.current = guards.findLast((guard) => guard.holds(byApp))
    return held.current !== undefined
  }, [])
  const blocker = useBlocker(shouldBlock)
  useEffect(() => {
    if (blocker.state !== 'blocked') return
    blocker.reset()
    held.current?.onHeld?.()
  }, [blocker])
  return null
}
