import { onTestFinished } from 'vitest'

/** The view transitions a page started while a test tracked them. */
export interface TrackedViewTransitions {
  /** Every transition started so far, oldest first. */
  started: ViewTransition[]
  /** Settles once every transition started so far has ended, skipped ones included. */
  finished: () => Promise<void>
}

/**
 * Records each view transition the page starts from here on, so a test can wait for them to end
 * before it changes the viewport, which aborts a running one and reports an unhandled rejection.
 * Call it before the action that starts the transition. Waiting on each transition's own
 * `finished` promise holds however late its animations start, since React first waits for fonts
 * and images, and however slowly the runner draws its frames.
 */
export function trackViewTransitions(): TrackedViewTransitions {
  const started: ViewTransition[] = []
  const original = document.startViewTransition
  document.startViewTransition = function (this: Document, ...args) {
    const transition = original.apply(this, args)
    started.push(transition)
    return transition
  } as typeof document.startViewTransition
  onTestFinished(() => {
    document.startViewTransition = original
  })
  return {
    started,
    finished: async () => {
      await Promise.allSettled(started.map((transition) => transition.finished))
    },
  }
}
