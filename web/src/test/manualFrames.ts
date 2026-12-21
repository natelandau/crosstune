import type { FrameSource } from '../ui/edgeScroll'

/** Frames a test steps by hand, each a fixed 16ms after the last, for a drag that scrolls. */
export function manualFrames() {
  let step: ((deltaMs: number) => void) | null = null
  const frames: FrameSource = (next) => {
    step = next
    return () => {
      step = null
    }
  }
  return {
    frames,
    /** Steps frames until `done` holds, at most `limit` of them. */
    runUntil: (done: () => boolean, limit = 500) => {
      for (let count = 0; count < limit && step && !done(); count++) step(16)
    },
  }
}
