import { AnimatePresence } from 'motion/react'
import { useContext, useEffect, type RefObject } from 'react'
import { TipCard } from '../../ui/TipCard'
import type { TipName } from '../../usage/events'
import { tipCopy, type TipInput } from './tipCopy'
import { TipContext, type ScreenTip } from './useTip'

/**
 * Draw tip `name` where a screen called `useTip`, while `tip` says it shows: its card enters and
 * leaves with its motion, and the next tip waits for its exit.
 * @param tip What `useTip(name, ...)` returned.
 * @param returnFocusRef The control the tip explains, which takes focus when the tip is closed.
 * @param returnFocusRowKey For a tip in a list, the key of the row it explains, which takes focus
 *   when the tip is closed.
 * @param className Classes for the card, such as its margin from the content around it.
 */
export function ClaimedTip({
  name,
  tip,
  returnFocusRef,
  returnFocusRowKey,
  className,
}: {
  name: TipName
  tip: ScreenTip
  returnFocusRef?: RefObject<HTMLElement | null>
  returnFocusRowKey?: string
  className?: string
}) {
  const { mountCard, input } = tip
  // A card that goes mid-exit still frees the slot: AnimatePresence completes an exit whose
  // subtree unmounts.
  useEffect(mountCard, [mountCard])
  return (
    <AnimatePresence onExitComplete={tip.onExitComplete}>
      {tip.show && input && (
        <TipShowing
          key={name}
          name={name}
          input={input}
          onClose={tip.close}
          returnFocusRef={returnFocusRef}
          returnFocusRowKey={returnFocusRowKey}
          className={className}
        />
      )}
    </AnimatePresence>
  )
}

/** One showing of a tip, which reads its words to a screen reader while it is mounted. */
function TipShowing({
  name,
  input,
  onClose,
  returnFocusRef,
  returnFocusRowKey,
  className,
}: {
  name: TipName
  input: TipInput
  onClose: () => void
  returnFocusRef?: RefObject<HTMLElement | null>
  returnFocusRowKey?: string
  className?: string
}) {
  const scheduler = useContext(TipContext)
  const { icon, title, line } = tipCopy(name, input)
  useEffect(() => {
    if (!scheduler) return
    const text = line ? `${title} ${line}` : title
    scheduler.announce(text)
    return () => scheduler.withdrawAnnouncement(text)
  }, [scheduler, title, line])
  return (
    <TipCard
      icon={icon}
      title={title}
      line={line}
      onClose={onClose}
      returnFocusRef={returnFocusRef}
      returnFocusRowKey={returnFocusRowKey}
      className={className}
    />
  )
}
