import { motion } from 'motion/react'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'
import { WALKTHROUGH_CARD_RADIUS_PX } from '../../../theme/shape'
import { KeyPill } from '../../../ui/KeyPill'
import { StatusGlyph } from '../../../ui/StatusGlyph'
import { keyModeLabel } from '../../tune/keyMode'
import type { SampleTune } from '../sample'
import { CARD_CARRY, CARD_LAYOUT_ID } from './tuneCardLayout'

// The row's insets at rest and as the card, the iOS values: the card takes more room inside its fill.
const ROW_INSETS = { block: '0.625rem', inline: '0.25rem' }
const CARD_INSETS = { block: '1.375rem', inline: '1.25rem' }

/**
 * A sample tune drawn as the catalog's row draws it: status glyph, title, and key pill, over a
 * hairline. As the card, the row takes the card's fill and room, so the list row grows into it.
 * The row that `carriesCard` lends its fill to the card the next pages carry.
 */
export function SampleTuneRow({
  tune,
  isCard = false,
  carriesCard = false,
}: {
  tune: SampleTune
  isCard?: boolean
  carriesCard?: boolean
}) {
  const insets = isCard ? CARD_INSETS : ROW_INSETS
  const grow = { duration: WALKTHROUGH_MOTION.arrival, ease: WALKTHROUGH_MOTION.arrivalEase }
  return (
    <div className="relative">
      <motion.div
        layoutId={carriesCard ? CARD_LAYOUT_ID : undefined}
        className="bg-surface absolute inset-0"
        // The radius in style, where Motion keeps it round while the carry scales the fill.
        style={{ borderRadius: WALKTHROUGH_CARD_RADIUS_PX }}
        initial={false}
        animate={{ opacity: isCard ? 1 : 0 }}
        transition={{ ...grow, ...CARD_CARRY }}
      />
      <motion.div
        className="bg-border absolute inset-x-0 bottom-0 h-px"
        initial={false}
        animate={{ opacity: isCard ? 0 : 1 }}
        transition={grow}
      />
      <motion.div
        className="relative flex items-center gap-3"
        initial={false}
        animate={{
          paddingBlock: insets.block,
          paddingInline: insets.inline,
        }}
        transition={grow}
      >
        <StatusGlyph status={tune.status} />
        <span className="t-body text-primary min-w-0 flex-1 truncate">{tune.name}</span>
        <KeyPill value={tune.key} suffix={keyModeLabel(tune.key, tune.mode).suffix} compact />
      </motion.div>
    </div>
  )
}
