import { motion, useIsPresent } from 'motion/react'
import { ViewTransition, type ReactNode } from 'react'
import { Dialog, Modal, ModalOverlay } from 'react-aria-components'
import { DURATION, EASE } from '../theme/motion'
import { useOverlayClaim } from './overlayClaim'
import { useFocusableWhileExiting } from './useFocusableWhileExiting'
import { ZOOM_CLASS } from './ZoomOrigin'

const MotionModalOverlay = motion.create(ModalOverlay)

/**
 * A dialog over the whole window on the page background, for content read at a distance, such
 * as lyrics or scans. It fades in and out; render it as the child of an `AnimatePresence`, which
 * keeps it through the fade out. Escape and a device back press call `onClose`, and focus
 * returns to the control that opened it.
 *
 * With `zoomName`, it zooms out of the `ZoomOrigin` of that name and back into it on close,
 * where the browser has view transitions. Its content leaves as the close starts, so the
 * transition pairs it with the origin, while the background fades as before.
 */
export function FullScreenCover({
  label,
  onClose,
  zoomName,
  children,
}: {
  /** The dialog's accessible name. */
  label: string
  onClose: () => void
  /** The name of the `ZoomOrigin` it zooms out of. */
  zoomName?: string
  children: ReactNode
}) {
  useOverlayClaim({ coversShell: true, close: onClose })
  const present = useIsPresent()
  const overlay = useFocusableWhileExiting<HTMLDivElement>()
  const zooms = zoomName !== undefined && typeof document.startViewTransition === 'function'
  return (
    // A fade only, under reduced motion too: nothing moves, so there is nothing to reduce.
    <MotionModalOverlay
      ref={overlay}
      isOpen
      onOpenChange={(open) => {
        if (!open) onClose()
      }}
      className="bg-page fixed inset-0 z-50"
      initial={{ opacity: 0 }}
      animate={{ opacity: 1 }}
      exit={{ opacity: 0 }}
      transition={{ duration: DURATION.base, ease: EASE }}
    >
      <Modal className="h-full w-full">
        <Dialog
          aria-label={label}
          className="flex h-full flex-col pr-[env(safe-area-inset-right)] pl-[env(safe-area-inset-left)] outline-none"
        >
          {zooms
            ? present && (
                <ViewTransition name={zoomName} share={ZOOM_CLASS} default="none">
                  <div className="bg-page flex min-h-0 flex-1 flex-col">{children}</div>
                </ViewTransition>
              )
            : children}
        </Dialog>
      </Modal>
    </MotionModalOverlay>
  )
}
