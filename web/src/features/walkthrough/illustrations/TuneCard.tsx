import { motion } from 'motion/react'
import { useRef, type ReactNode } from 'react'
import { WALKTHROUGH_CARD_RADIUS_PX } from '../../../theme/shape'
import { useElementSize } from '../../../ui/useElementSize'
import { CARD_CARRY, CARD_LAYOUT_ID, CONTROL_PANEL } from './tuneCardLayout'

/**
 * The followed tune's card, which the everything, recording, and practice pages carry from one
 * to the next. Use it for any page whose drawing sits on that card: its fill is the carried
 * piece, and `children` draw at their own size over it, centered, scaled down when the card is
 * taller than the drawing's room so it never spills over the words below.
 */
export function TuneCard({ children }: { children: ReactNode }) {
  const roomRef = useRef<HTMLDivElement>(null)
  const contentRef = useRef<HTMLDivElement>(null)
  const room = useElementSize(roomRef)
  const content = useElementSize(contentRef)
  const scale =
    content.height > 0 && room.height > 0 ? Math.min(1, room.height / content.height) : 1
  // Nothing draws until both are measured, so no frame shows the card spilling past its room,
  // and the fill joins the carry only with its real size.
  const isMeasured = content.height > 0 && room.height > 0
  return (
    <div ref={roomRef} className="relative h-full w-full">
      <div className="absolute inset-0 flex items-center justify-center">
        {isMeasured && (
          // The fill takes the scaled contents' size, so the carried frame ends where the card
          // draws. A leaf, so the carry's scale stretches no text.
          <motion.div
            layoutId={CARD_LAYOUT_ID}
            // Never changes, so the fill carries only as its page arrives or leaves. A resize
            // snaps it with the content rather than trailing behind.
            layoutDependency={CARD_LAYOUT_ID}
            transition={CARD_CARRY}
            className="bg-surface shrink-0"
            style={{
              width: content.width * scale,
              height: content.height * scale,
              borderRadius: WALKTHROUGH_CARD_RADIUS_PX,
            }}
          />
        )}
      </div>
      <div className="absolute inset-0 flex items-center justify-center">
        <div
          ref={contentRef}
          className="w-full shrink-0"
          style={{ transform: `scale(${scale})`, opacity: isMeasured ? 1 : 0 }}
        >
          {children}
        </div>
      </div>
    </div>
  )
}

/** A tile on the card: a drawing of what the tune keeps over its name and a line saying what it holds. */
export function SampleCardTile({
  title,
  detail,
  children,
}: {
  title: string
  detail: string
  children: ReactNode
}) {
  return (
    <div className={`${CONTROL_PANEL} flex min-w-0 flex-col gap-0.5`}>
      <div className="mb-2 h-16">{children}</div>
      <span className="t-caption text-primary truncate font-semibold">{title}</span>
      <span className="t-caption text-secondary truncate">{detail}</span>
    </div>
  )
}
