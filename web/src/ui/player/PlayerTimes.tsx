import { useSyncExternalStore, type CSSProperties, type ReactNode } from 'react'
import { clamp } from '../../math'
import { formatDuration } from '../../text/format'
import type { Moving } from '../moving'

export const ELAPSED_LABEL = 'Elapsed'
const REMAINING_LABEL = 'Remaining'

/** `Elapsed 0:42`, the elapsed timer's name. */
export function ELAPSED(time: string): string {
  return `${ELAPSED_LABEL} ${time}`
}

/** `Remaining 1:18`, the remaining timer's name, which leaves out the visible minus. */
export function REMAINING(time: string): string {
  return `${REMAINING_LABEL} ${time}`
}

/**
 * The elapsed time and the time left, with `children`, such as a scrubber, between them. Both
 * are held to the recording, and they render only as their text changes.
 */
export function PlayerTimes({
  playhead,
  lengthMs,
  className,
  style,
  timeClassName,
  children,
}: {
  playhead: Moving<number>
  lengthMs: number
  className: string
  style?: CSSProperties
  timeClassName?: string
  children?: ReactNode
}) {
  const shown = useSyncExternalStore(playhead.subscribe, () => {
    const ms = clamp(playhead.get(), 0, lengthMs)
    return `${formatDuration(ms)}|${formatDuration(lengthMs - ms)}`
  })
  const [elapsed = '', remaining = ''] = shown.split('|')
  return (
    <span className={className} style={style}>
      <span role="timer" aria-live="off" aria-label={ELAPSED(elapsed)} className={timeClassName}>
        {elapsed}
      </span>
      {children}
      <span
        role="timer"
        aria-live="off"
        aria-label={REMAINING(remaining)}
        className={timeClassName}
      >
        {/* The true minus, so the sign keeps one width beside the elapsed time. */}
        {`−${remaining}`}
      </span>
    </span>
  )
}
