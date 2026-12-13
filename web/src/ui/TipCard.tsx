import { X, type LucideIcon } from 'lucide-react'
import { motion, useReducedMotionConfig } from 'motion/react'
import { useRef, type RefObject } from 'react'
import { Button } from 'react-aria-components'
import { WALKTHROUGH_MOTION } from '../theme/motion'
import { ROW_SELECTOR } from './reorder'
import { TAP_AREA } from './tapArea'

/** The accessible name of a tip's close button. */
export const CLOSE_TIP = 'Close Tip'

const ARRIVAL = { duration: WALKTHROUGH_MOTION.arrival, ease: WALKTHROUGH_MOTION.arrivalEase }
const DEPARTURE = { duration: WALKTHROUGH_MOTION.departure, ease: WALKTHROUGH_MOTION.departureEase }
const INSTANT = { duration: 0 }

const FOCUSABLE =
  'a[href], button:not([disabled]), input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])'

/** The first focusable element after `card` in the page, else the last one before it. */
function neighborOf(card: Element): HTMLElement | null {
  const others = [...document.querySelectorAll<HTMLElement>(FOCUSABLE)].filter(
    (element) =>
      !card.contains(element) && !element.closest('[inert]') && element.checkVisibility(),
  )
  const follows = (element: Element) =>
    (card.compareDocumentPosition(element) & Node.DOCUMENT_POSITION_FOLLOWING) !== 0
  return others.find(follows) ?? others.findLast((element) => !follows(element)) ?? null
}

/**
 * The row keyed `key` in the list that holds `card`, looked up as the card closes, since the list
 * may have drawn the row again since the card mounted.
 */
function rowInListOf(card: Element, key: string): HTMLElement | null {
  return (
    card
      .closest('[role="grid"]')
      ?.querySelector<HTMLElement>(`${ROW_SELECTOR}[data-key="${CSS.escape(key)}"]`) ?? null
  )
}

/**
 * A one-time tip inline in the content, on the inverse surface so it stands apart from the page:
 * its icon on a faint accent disc, its title and any line, and a round close button. Put it in an
 * `AnimatePresence`: it opens a gap and rises into it, and on removal sinks and closes the gap.
 * Under reduced motion it appears and goes in place. It is no live region: the caller announces
 * its words, from a region mounted before the card, which a screen reader hears. Closing it
 * moves focus to the control the tip explains, `returnFocusRef` or the row keyed
 * `returnFocusRowKey` in the card's own list, else to the next control on the page, so focus
 * never drops to the page as the close button goes.
 */
export function TipCard({
  icon: Icon,
  title,
  line,
  onClose,
  returnFocusRef,
  returnFocusRowKey,
  className = '',
}: {
  icon: LucideIcon
  title: string
  line?: string
  onClose: () => void
  returnFocusRef?: RefObject<HTMLElement | null>
  /** For a card between a list's rows: the key of the row it explains. */
  returnFocusRowKey?: string
  /**
   * Classes for the card, such as the margin that spaces it from the content around it. They
   * sit inside the opening gap, so the space opens and closes with the card.
   */
  className?: string
}) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const root = useRef<HTMLDivElement>(null)

  const close = () => {
    const card = root.current
    const row =
      card && returnFocusRowKey !== undefined ? rowInListOf(card, returnFocusRowKey) : null
    const target = returnFocusRef?.current ?? row ?? (card && neighborOf(card))
    target?.focus({ preventScroll: true })
    onClose()
  }

  return (
    <motion.div
      ref={root}
      className="overflow-hidden"
      initial={reduceMotion ? false : { height: 0 }}
      animate={{ height: 'auto', transition: reduceMotion ? INSTANT : ARRIVAL }}
      exit={{
        height: 0,
        transition: reduceMotion ? INSTANT : { ...DEPARTURE, delay: WALKTHROUGH_MOTION.stagger },
      }}
    >
      <motion.div
        className={`bg-inverse-surface text-on-inverse-surface flex items-start gap-3 rounded-(--radius) py-3.5 ps-4 pe-2 ${className}`}
        initial={reduceMotion ? false : { opacity: 0, y: WALKTHROUGH_MOTION.rise }}
        animate={{
          opacity: 1,
          y: 0,
          transition: reduceMotion ? INSTANT : { ...ARRIVAL, delay: WALKTHROUGH_MOTION.stagger },
        }}
        exit={{
          opacity: 0,
          y: reduceMotion ? 0 : WALKTHROUGH_MOTION.rise,
          transition: reduceMotion ? INSTANT : DEPARTURE,
        }}
      >
        <span aria-hidden className="relative grid size-8 shrink-0 place-items-center">
          <span className="absolute inset-0 rounded-full bg-(--inverse-accent) opacity-15" />
          <Icon className="relative size-4 text-(--inverse-accent)" />
        </span>
        <div className="t-secondary flex min-w-0 flex-1 flex-col gap-0.5">
          <p className="font-semibold">{title}</p>
          {line && <p className="opacity-78">{line}</p>}
        </div>
        <Button
          aria-label={CLOSE_TIP}
          onPress={close}
          className={`group grid size-8 shrink-0 cursor-default place-items-center rounded-full ${TAP_AREA}`}
        >
          <span
            aria-hidden
            className="bg-on-inverse-surface col-start-1 row-start-1 size-7 rounded-full opacity-12 group-hover:opacity-20"
          />
          <X aria-hidden className="col-start-1 row-start-1 size-3.5" strokeWidth={2.5} />
        </Button>
      </motion.div>
    </motion.div>
  )
}
