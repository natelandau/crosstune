import { useEffect, useRef } from 'react'
import { useLatest } from './useLatest'

/**
 * Put inside an overlay to hear that it has left the page, its exit included. React Aria has
 * asked for the frame it hands focus back in by then, so a frame asked for here comes after.
 */
export function LeaveReport({ onLeave }: { onLeave?: () => void }) {
  const onLeaveRef = useLatest(onLeave)
  const mounted = useRef(false)
  useEffect(() => {
    mounted.current = true
    const reportIfGone = () => {
      if (!mounted.current) onLeaveRef.current?.()
    }
    return () => {
      mounted.current = false
      // StrictMode runs this once as the overlay mounts, then mounts it again at once.
      queueMicrotask(reportIfGone)
    }
  }, [onLeaveRef])
  return null
}
