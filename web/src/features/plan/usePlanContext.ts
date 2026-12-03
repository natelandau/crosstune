import { usePlanOrUnknown } from '../../billing/usePlan'
import {
  usePlayingRecordings,
  usePlayingRecordingsSettled,
} from '../../billing/usePlayingRecordings'
import type { PremiumReason } from '../../usage/events'
import type { RecordingView } from '../recordings/useRecordings'
import { planContext, type PlanContext, type PremiumSubject } from './planCopy'
import { useLiveRecordingView } from './useLiveRecordingView'

export interface PlanContextRead {
  /** Null while nothing asks for the plan, and until what it counts has read. */
  context: PlanContext | null
  /** The subject's recording, live: null once gone or with no subject, undefined until read. */
  subjectView: RecordingView | null | undefined
}

/**
 * What the Plan shows for `reason`, from whether the account had Premium, its recordings, and
 * `subject`, the one recording it shows for. A caller that already holds the subject's live
 * recording passes it as `knownView`, so it is not read twice.
 */
export function usePlanContext(
  reason: PremiumReason | null,
  subject: PremiumSubject | null,
  knownView?: RecordingView,
): PlanContextRead {
  const plan = usePlanOrUnknown()
  const { room, counted, limit } = usePlayingRecordings()
  const settled = usePlayingRecordingsSettled()
  // Only a free plan's recordings context honors a subject, so no other reads one.
  const freeRecordings = reason === 'recordings' && plan.kind === 'free'
  const readView = useLiveRecordingView(
    knownView || !freeRecordings ? null : (subject?.recordingId ?? null),
  )
  const subjectView = knownView ?? readView
  // Until the read answers the caller's subject stands, so the action does not flicker as the
  // plan shows; a recording deleted since leaves none.
  const named = subjectView === undefined ? subject : subjectView && subject
  // Held until the recordings read, so the line never names a count that then changes.
  const context =
    reason && (!freeRecordings || settled)
      ? planContext({ reason, hadPremium: plan.hadPremium, room, counted, limit, subject: named })
      : null
  return { context, subjectView }
}
