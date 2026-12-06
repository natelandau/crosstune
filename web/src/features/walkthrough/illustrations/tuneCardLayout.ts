import { WALKTHROUGH_MOTION } from '../../../theme/motion'

/** The card's id across pages, so the filters page's tune row grows into the card the next pages carry. */
export const CARD_LAYOUT_ID = 'walkthrough-card'

/** The card fill's carry between pages, the page arrival's timing. */
export const CARD_CARRY = {
  layout: { duration: WALKTHROUGH_MOTION.arrival, ease: WALKTHROUGH_MOTION.arrivalEase },
}

/** The page-colored panel a piece of the card sits on, such as its links or a tile. */
export const CARD_PANEL = 'bg-page rounded-(--radius-walkthrough-panel)'

/**
 * The panel a piece sits on inside the card at the card's full width, such as a practice
 * control, a tile, or a recording's row.
 */
export const CONTROL_PANEL = `${CARD_PANEL} w-full p-3`
