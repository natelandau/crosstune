import { useEffect, useId, useRef } from 'react'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import type { PremiumAction } from '../../usage/events'
import { Button } from '../../ui/Button'
import { ErrorLine } from '../../ui/ErrorLine'
import { scrim, SHEET } from '../../ui/sheetGeometry'
import { renderOfferChoice } from './renderOfferChoice'
import type { RecordingView } from '../recordings/useRecordings'
import { PlanExport, PlanPanel } from './PlanPanel'
import { SUBSCRIBE_UNAVAILABLE_TITLE, type PlanAction } from './planCopy'
import { usePremiumSheet, usePurchaseSettled } from './PremiumSheetProvider'
import { RenewalTerms } from './RenewalTerms'
import { usePlanContext } from './usePlanContext'
import { usePlanOffer } from './usePlanOffer'

const PREMIUM_ACTION: PremiumAction = 'open_recording'

/**
 * The Plan sheet as a panel over `view`, a recording the account's plan does not play. It cannot be
 * closed: `RecordingPlanGate` places it over the page body and makes the body inert, leaving
 * the page's header and navigation live. Subscribe opens the store's checkout at once. `error` is
 * the page's last failed action, which the body it covers cannot show.
 */
export function RecordingPlanOverlay({
  view,
  onAction,
  error,
}: {
  /** The page's live recording. */
  view: RecordingView
  onAction: (action: PlanAction) => void
  error: string | null
}) {
  const headlineId = useId()
  const bodyId = useId()
  const premium = usePremiumSheet()
  const analytics = useAnalytics()
  const settled = usePurchaseSettled()
  const { context } = usePlanContext('recordings', { recordingId: view.recording.id }, view)
  const offer = usePlanOffer(
    true,
    settled,
    (period) => void premium.checkout(period, PREMIUM_ACTION),
  )
  const { chosen, price, primary } = offer
  // premium_offer_shown goes once per mount, even when the effect runs twice
  const shownSent = useRef(false)
  useEffect(() => {
    if (shownSent.current) return
    shownSent.current = true
    analytics.send('premium_offer_shown', { reason: 'recordings', action: PREMIUM_ACTION })
  }, [analytics])
  return (
    <div
      className="absolute inset-0 z-10 flex justify-center overflow-y-auto px-4 pt-2 pb-4"
      style={{ backgroundColor: scrim(1) }}
    >
      <section
        aria-labelledby={headlineId}
        aria-describedby={context?.body ? bodyId : undefined}
        className="bg-page flex h-fit max-w-full flex-col gap-3 rounded-(--radius) p-4 shadow-(--shadow-float)"
        style={{ width: SHEET.width }}
      >
        <PlanPanel context={context} headlineId={headlineId} bodyId={bodyId} />
        <ErrorLine error={error} place="stack" />
        <div className="flex flex-col gap-3 pt-4">
          {/* An overlay raises no alert, so it says the store cannot answer in its line. */}
          {renderOfferChoice(offer, offer.unavailable ? SUBSCRIBE_UNAVAILABLE_TITLE : offer.line)}
          {primary && (
            <Button
              variant="primary"
              fullWidth
              size="large"
              label={primary.label}
              onPress={primary.onPress}
              isDisabled={primary.isDisabled}
            />
          )}
          <PlanExport context={context} onAction={onAction} />
          {chosen && price && <RenewalTerms price={price} period={chosen} />}
        </div>
      </section>
    </div>
  )
}
