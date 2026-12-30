/** The most waits for a busy server before a request is given up. */
const MOST_WAITS = 3
const DEFAULT_WAIT_SECONDS = 5
const LONGEST_WAIT_SECONDS = 60

/** Resolves after `ms`, or at once when any of the signals aborts. */
export function waitFor(ms: number, ...signals: AbortSignal[]): Promise<void> {
  return new Promise((resolve) => {
    if (signals.some(({ aborted }) => aborted)) {
      resolve()
      return
    }
    const end = () => {
      clearTimeout(timer)
      for (const signal of signals) signal.removeEventListener('abort', end)
      resolve()
    }
    const timer = setTimeout(end, ms)
    for (const signal of signals) signal.addEventListener('abort', end)
  })
}

/** Give what `work` resolves with, or `fallback` when it takes longer than `ms`. */
export async function withinTime<T, F>(work: Promise<T>, ms: number, fallback: F): Promise<T | F> {
  let timer: ReturnType<typeof setTimeout> | undefined
  const timeUp = new Promise<F>((resolve) => {
    timer = setTimeout(() => resolve(fallback), ms)
  })
  try {
    return await Promise.race([work, timeUp])
  } finally {
    clearTimeout(timer)
  }
}

/**
 * Wait until a busy server can be asked again, or until a signal aborts. Gives false, with no
 * wait, when the request is to be given up: after too many waits, or for a wait that is too long.
 *
 * @param waits - How many waits the request had before this one.
 * @param waitSeconds - The wait that the server asked for, or null when it named none.
 */
export async function waitForServer(
  waits: number,
  waitSeconds: number | null,
  ...signals: AbortSignal[]
): Promise<boolean> {
  const seconds = waitSeconds ?? DEFAULT_WAIT_SECONDS
  if (waits === MOST_WAITS || seconds > LONGEST_WAIT_SECONDS) return false
  await waitFor(seconds * 1000, ...signals)
  return true
}
