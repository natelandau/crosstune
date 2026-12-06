import type { Ref } from 'react'
import { Button } from '../../ui/Button'
import { PageDots } from '../../ui/PageDots'
import { showsSkip, WALKTHROUGH_PAGES, type WalkthroughPage } from './pages'
import type { WalkthroughLayout } from './useDesktopWalkthrough'
import { BACK, CONTINUE, pagePosition, SKIP, START } from './walkthroughCopy'

/**
 * The walkthrough's controls, rendered after the page, so a screen reader reaches the page's
 * words first, as on iOS; the frame's grid places each row. On a phone: Skip in the frame's top
 * row (pages 1 to 5), then the dots and Continue, or Start on the last page, in its bottom row.
 * On a desktop window: one row under the page with Skip, the dots, then Back and Continue or
 * Start.
 */
export function WalkthroughControls({
  layout,
  page,
  continueRef,
  onSkip,
  onShow,
  onBack,
  onContinue,
  onStart,
}: {
  layout: WalkthroughLayout
  page: WalkthroughPage
  continueRef: Ref<HTMLButtonElement>
  onSkip: () => void
  onShow: (page: WalkthroughPage) => void
  onBack: () => void
  onContinue: () => void
  onStart: () => void
}) {
  const isFirst = page === WALKTHROUGH_PAGES[0]
  const isLast = page === 'start'
  const skipButton = showsSkip(page) && <Button variant="text" label={SKIP} onPress={onSkip} />
  const dots = (
    <PageDots pages={WALKTHROUGH_PAGES} current={page} label={pagePosition} onShow={onShow} />
  )
  const continueButton = (
    <Button
      ref={continueRef}
      variant="primary"
      size="large"
      fullWidth={layout === 'phone'}
      label={isLast ? START : CONTINUE}
      onPress={isLast ? onStart : onContinue}
      showDone={false}
    />
  )

  if (layout === 'desktop') {
    return (
      <div className="row-start-2 grid grid-cols-3 items-center">
        <div className="flex">{skipButton}</div>
        <div className="flex justify-center">{dots}</div>
        <div className="flex justify-end gap-3">
          {!isFirst && <Button variant="secondary" size="large" label={BACK} onPress={onBack} />}
          {continueButton}
        </div>
      </div>
    )
  }
  return (
    <>
      <div className="row-start-1 flex min-h-(--size-regular) items-center">{skipButton}</div>
      <div className="row-start-3 flex flex-col items-center gap-4">
        {dots}
        {continueButton}
      </div>
    </>
  )
}
