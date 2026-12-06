import {
  AnimatePresence,
  motion,
  useDragControls,
  useIsPresent,
  useReducedMotionConfig,
  type PanInfo,
  type Transition,
} from 'motion/react'
import {
  useEffect,
  useRef,
  useState,
  type KeyboardEvent,
  type PointerEvent,
  type ReactNode,
} from 'react'
import { Dialog, Modal, ModalOverlay } from 'react-aria-components'
import { WALKTHROUGH_MOTION } from '../../theme/motion'
import { scrim } from '../../ui/sheetGeometry'
import { useOverlayClaim } from '../../ui/overlayClaim'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import {
  analyticsName,
  endWelcome,
  nextStep,
  previousStep,
  showPage,
  showsSkip,
  type WalkthroughPage,
  type WalkthroughStep,
} from './pages'
import { useBrowserBackEntry } from './browserBack'
import { clearWalkthroughPending } from './pendingWalkthrough'
import { WalkthroughControls } from './WalkthroughControls'
import { WalkthroughPageView } from './WalkthroughPageView'
import { WalkthroughWelcome } from './WalkthroughWelcome'
import { WALKTHROUGH_LABEL } from './walkthroughCopy'
import { PageArrivedContext } from './pageArrival'
import {
  renderWalkthroughIllustration,
  type RenderIllustration,
} from './illustrations/walkthroughIllustration'
import { performanceClock } from './timeline'
import { useDesktopWalkthrough, type WalkthroughLayout } from './useDesktopWalkthrough'

/** Any element that takes its own Enter, so Enter on it never also presses Continue. */
const INTERACTIVE_CONTROL =
  'button, a[href], input, select, textarea, [contenteditable]:not([contenteditable="false"]), [role="button"], [role="link"], [role="checkbox"], [role="switch"], [role="menuitem"], [role="option"], [role="tab"]'

/** How far, in px, a swipe must travel, or be thrown, to change the page. */
const SWIPE_DISTANCE = 60
/** How much of a swipe's travel the page follows, so it reads as a pull rather than a move. */
const DRAG_SHARE = 0.4
/** How far ahead, in seconds, a swipe's release speed carries it, as a throw. */
const THROW_SECONDS = 0.2

/**
 * The first-run walkthrough: the welcome screen, then the pages with Skip, the dots, and Continue
 * or Start. Over the whole window on a phone; on a desktop window, a dialog card over the dimmed
 * app, with Back as well. Start and Skip, and a device back as Skip, end it for `userId`. On a
 * desktop window Escape ends it as Skip or Start would, and Enter presses Continue or Start; on a
 * phone Escape does nothing.
 */
export function Walkthrough({
  userId,
  renderIllustration = renderWalkthroughIllustration,
  clock = performanceClock,
}: {
  userId: string
  renderIllustration?: RenderIllustration
  clock?: () => number
}) {
  const analytics = useAnalytics()
  const reduceMotion = useReducedMotionConfig() ?? false
  const [step, setStep] = useState<WalkthroughStep>({ kind: 'welcome' })
  // The first page has finished fading in. Paging waits for it, so page 1 reports first.
  const [firstPageArrived, setFirstPageArrived] = useState(false)
  const [pageChanges, setPageChanges] = useState(0)
  const continueRef = useRef<HTMLButtonElement>(null)
  const dialogRef = useRef<HTMLElement>(null)
  const dragControls = useDragControls()
  const onPage = step.kind === 'page'
  const desktop = useDesktopWalkthrough()
  const layout: WalkthroughLayout = desktop ? 'desktop' : 'phone'

  useEffect(() => {
    const timer = setTimeout(() => setStep(endWelcome), WALKTHROUGH_MOTION.welcomeShowingMs)
    return () => clearTimeout(timer)
  }, [])

  useEffect(() => {
    if (onPage) continueRef.current?.focus()
  }, [onPage])

  // Switching layouts remounts the controls, which drops focus from Continue or a dot.
  useEffect(() => {
    const dialog = dialogRef.current
    if (dialog && !dialog.contains(document.activeElement)) continueRef.current?.focus()
  }, [desktop])

  const reportSkip = () => {
    if (step.kind === 'page' && showsSkip(step.page)) {
      analytics.send('walkthrough_skipped', { page: analyticsName(step.page) })
    }
  }

  // The browser's Back has already left the entry, so it closes without releasing it.
  const releaseBrowserEntry = useBrowserBackEntry(() => {
    reportSkip()
    clearWalkthroughPending(userId)
  })

  const finish = () => {
    releaseBrowserEntry()
    clearWalkthroughPending(userId)
  }

  const skip = () => {
    reportSkip()
    finish()
  }

  useOverlayClaim({ coversShell: true, close: skip })

  const markFirstPageArrived = () => {
    if (firstPageArrived || step.kind !== 'page') return
    setFirstPageArrived(true)
    analytics.send('walkthrough_page_viewed', { page: analyticsName(step.page) })
  }

  const move = (change: (current: WalkthroughStep) => WalkthroughStep) => {
    if (!firstPageArrived || step.kind !== 'page') return
    const next = change(step)
    if (next.kind !== 'page' || next.page === step.page) return
    setStep(next)
    setPageChanges((count) => count + 1)
    analytics.send('walkthrough_page_viewed', { page: analyticsName(next.page) })
  }

  const onKeyDown = (event: KeyboardEvent) => {
    // A modified key is the browser's or the system's, such as Back or select-by-word.
    if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return
    if (event.key === 'ArrowLeft' || event.key === 'ArrowRight') {
      event.preventDefault()
      move(event.key === 'ArrowRight' ? nextStep : previousStep)
      return
    }
    if (!desktop || step.kind !== 'page') return
    if (event.key === 'Escape') {
      event.preventDefault()
      if (showsSkip(step.page)) skip()
      else finish()
    } else if (event.key === 'Enter') {
      // A focused control, such as Back or a dot, takes its own Enter.
      if (event.target instanceof Element && event.target.closest(INTERACTIVE_CONTROL)) return
      event.preventDefault()
      continueRef.current?.click()
    }
  }

  // Only a finger drags the page; a mouse keeps selecting text.
  const onPointerDown = (event: PointerEvent) => {
    if (event.pointerType === 'touch') dragControls.start(event)
  }

  const onDragEnd = (_event: unknown, info: PanInfo) => {
    if (Math.abs(info.offset.x) <= Math.abs(info.offset.y)) return
    const travel = info.offset.x + info.velocity.x * THROW_SECONDS
    if (travel < -SWIPE_DISTANCE) move(nextStep)
    else if (travel > SWIPE_DISTANCE) move(previousStep)
  }

  const fade = {
    duration: reduceMotion ? 0 : WALKTHROUGH_MOTION.welcomeFade,
    ease: WALKTHROUGH_MOTION.fadeEase,
  }

  return (
    <ModalOverlay
      isOpen
      isDismissable={false}
      isKeyboardDismissDisabled
      className={desktop ? 'fixed inset-0 z-50 p-6' : 'bg-page fixed inset-0 z-50'}
      style={desktop ? { backgroundColor: scrim(1) } : undefined}
    >
      {/* Hears the keys from the dialog itself too, which takes focus on a click in a blank
          area. The dialog takes no key handler of its own. */}
      <div
        className={desktop ? 'flex h-full w-full items-center justify-center' : 'h-full w-full'}
        onKeyDown={onKeyDown}
      >
        <Modal
          className={
            desktop
              ? 'bg-page max-w-walkthrough-card h-(--walkthrough-dialog-height) w-full overflow-hidden rounded-(--radius-walkthrough-dialog) shadow-(--shadow-float)'
              : 'h-full w-full'
          }
        >
          <Dialog
            ref={dialogRef}
            aria-label={WALKTHROUGH_LABEL}
            className="relative h-full outline-none"
          >
            <AnimatePresence initial={false} onExitComplete={markFirstPageArrived}>
              {step.kind === 'welcome' ? (
                <WelcomeSlot key="welcome" transition={fade} />
              ) : (
                <motion.div
                  key="pages"
                  className="absolute inset-0 flex overflow-y-auto pt-[env(safe-area-inset-top)] pr-[env(safe-area-inset-right)] pb-[env(safe-area-inset-bottom)] pl-[env(safe-area-inset-left)]"
                  initial={{ opacity: 0 }}
                  animate={{ opacity: 1 }}
                  transition={fade}
                >
                  <div
                    className={
                      desktop
                        ? 'm-auto grid min-h-full w-full grid-rows-[1fr_auto] gap-8 px-14 pt-12 pb-8'
                        : 'max-w-walkthrough m-auto grid min-h-(--walkthrough-min-height) w-full grid-rows-[auto_1fr_auto] gap-4 px-6 py-4'
                    }
                  >
                    <motion.div
                      className={`grid touch-pan-y ${desktop ? 'row-start-1 items-center' : 'row-start-2'}`}
                      drag="x"
                      dragListener={false}
                      dragControls={dragControls}
                      dragConstraints={{ left: 0, right: 0 }}
                      dragElastic={reduceMotion ? 0 : DRAG_SHARE}
                      onPointerDown={onPointerDown}
                      onDragEnd={onDragEnd}
                    >
                      <AnimatePresence initial={false}>
                        <PageSlot
                          key={step.page}
                          page={step.page}
                          movedBack={step.movedBack}
                          pageChanges={pageChanges}
                          firstPageArrived={firstPageArrived}
                          layout={layout}
                          illustration={
                            step.page === 'start' ? null : renderIllustration(step.page, clock)
                          }
                        />
                      </AnimatePresence>
                    </motion.div>
                    <WalkthroughControls
                      layout={layout}
                      page={step.page}
                      continueRef={continueRef}
                      onSkip={skip}
                      onShow={(page) => move((current) => showPage(current, page))}
                      onBack={() => move(previousStep)}
                      onContinue={() => move(nextStep)}
                      onStart={finish}
                    />
                  </div>
                </motion.div>
              )}
            </AnimatePresence>
          </Dialog>
        </Modal>
      </div>
    </ModalOverlay>
  )
}

/** The welcome screen while it shows and fades out, hidden from focus and screen readers as it leaves. */
function WelcomeSlot({ transition }: { transition: Transition }) {
  const isPresent = useIsPresent()
  return (
    <motion.div
      className="absolute inset-0"
      inert={!isPresent}
      exit={{ opacity: 0 }}
      transition={transition}
    >
      <WalkthroughWelcome />
    </motion.div>
  )
}

/**
 * One page in the stack of the page arriving and the page leaving. Going forward the page slides
 * in; going back, and under reduced motion, it fades. A leaving page is hidden from focus and
 * screen readers at once. After each page change the shown page takes focus on its headline,
 * which makes a screen reader announce it. The page tells its illustration when it has arrived:
 * when its arrival finishes, or at once under reduced motion.
 */
function PageSlot({
  page,
  movedBack,
  pageChanges,
  firstPageArrived,
  layout,
  illustration,
}: {
  page: WalkthroughPage
  movedBack: boolean
  /** How many times the walkthrough has changed page. The first page takes no focus. */
  pageChanges: number
  /** The first page has finished fading in over the welcome screen. */
  firstPageArrived: boolean
  layout: WalkthroughLayout
  illustration: ReactNode
}) {
  const isPresent = useIsPresent()
  const headingRef = useRef<HTMLHeadingElement>(null)
  // Also when a leaving page comes back before it is gone, as the same element.
  useEffect(() => {
    if (isPresent && pageChanges > 0) headingRef.current?.focus()
  }, [isPresent, pageChanges])
  const reduceMotion = useReducedMotionConfig() ?? false
  // The first page arrives with the pages' fade over the welcome screen, not on its own.
  const [arrived, setArrived] = useState(pageChanges === 0 || reduceMotion)
  // A page that starts to leave arrives again when it comes back, so its steps start over.
  if (!isPresent && arrived) setArrived(false)
  if (isPresent && reduceMotion && !arrived) setArrived(true)
  const slides = !reduceMotion && !movedBack
  const reducedFade = {
    duration: WALKTHROUGH_MOTION.reducedFade,
    ease: WALKTHROUGH_MOTION.fadeEase,
  }
  return (
    <motion.div
      className="[grid-area:1/1]"
      inert={!isPresent}
      initial={{ opacity: 0, x: slides ? WALKTHROUGH_MOTION.pageSlide : 0 }}
      animate={{
        opacity: 1,
        x: 0,
        transition: reduceMotion
          ? reducedFade
          : { duration: WALKTHROUGH_MOTION.arrival, ease: WALKTHROUGH_MOTION.arrivalEase },
      }}
      exit={{
        opacity: 0,
        transition: reduceMotion
          ? reducedFade
          : { duration: WALKTHROUGH_MOTION.departure, ease: WALKTHROUGH_MOTION.departureEase },
      }}
      onAnimationComplete={() => {
        if (isPresent) setArrived(true)
      }}
    >
      <PageArrivedContext value={firstPageArrived && arrived && isPresent}>
        <WalkthroughPageView
          page={page}
          layout={layout}
          headingRef={headingRef}
          illustration={illustration}
        />
      </PageArrivedContext>
    </motion.div>
  )
}
