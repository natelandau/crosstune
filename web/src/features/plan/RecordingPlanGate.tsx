import type { ReactNode } from 'react'
import type { PremiumEntry } from '../../usage/events'
import type { RecordingView } from '../recordings/useRecordings'
import { RecordingPlanOverlay } from './RecordingPlanOverlay'
import type { PlanAction } from './planCopy'

/**
 * A recording page's body, covered by the Plan overlay unless the recording `plays`: the body
 * goes inert under the overlay, and the page's `error` shows on the overlay instead. The body
 * renders with the error it shows, null while covered.
 */
export function RecordingPlanGate({
  view,
  plays,
  error,
  onAction,
  from,
  className,
  children,
}: {
  /** The page's live recording; the overlay waits for it. */
  view: RecordingView | null
  /** Whether the recording's controls play it. */
  plays: boolean
  error: string | null
  onAction: (action: PlanAction) => void
  from: PremiumEntry
  /** The body's own layout, which both wrappers pass through. */
  className: string
  children: (bodyError: string | null) => ReactNode
}) {
  return (
    <div className={`relative isolate ${className}`}>
      <div
        inert={!plays}
        // Its own stacking context, so nothing inside it, such as the zoom over the waveform,
        // draws over the overlay.
        className={`${className} ${plays ? '' : 'relative z-0'}`}
      >
        {children(plays ? error : null)}
      </div>
      {view && !plays && (
        <RecordingPlanOverlay view={view} onAction={onAction} error={error} from={from} />
      )}
    </div>
  )
}
