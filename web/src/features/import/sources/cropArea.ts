import type { PagePosition } from '../../../api/types'

const LEFT_MARGIN = 0.04

/**
 * The part of the page to show for a position, with a line more above and below and some more on
 * the left, as a position can be about a line off. Null for a position that is not on the page.
 */
export function cropArea({ left, top, right, bottom }: PagePosition): PagePosition | null {
  if (!(left >= 0 && left < right && right <= 1 && top >= 0 && top < bottom && bottom <= 1)) {
    return null
  }
  const lineHeight = bottom - top
  return {
    left: Math.max(0, left - LEFT_MARGIN),
    top: Math.max(0, top - lineHeight),
    right,
    bottom: Math.min(1, bottom + lineHeight),
  }
}
