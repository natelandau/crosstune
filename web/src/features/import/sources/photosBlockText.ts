import {
  DAY_LIMIT_REACHED,
  freeReadsUsedText,
  monthLimitText,
  PHOTOS_UNAVAILABLE,
} from '../importCopy'
import type { Allowance } from './useAllowance'

/** Why photos cannot be read now, in words for the person, or null when they can be. */
export function photosBlockText({
  photosBlock,
  allowance,
}: Pick<Allowance, 'photosBlock' | 'allowance'>): string | null {
  switch (photosBlock) {
    case null:
      return null
    case 'free':
      // With no allowance to name the number, only the way on is known.
      return allowance?.limit ? freeReadsUsedText(allowance.limit) : PHOTOS_UNAVAILABLE
    case 'day':
      return DAY_LIMIT_REACHED
    case 'month':
      return monthLimitText(monthReset(allowance?.month_resets_on ?? null))
    case 'unavailable':
      return PHOTOS_UNAVAILABLE
  }
}

/** The day that the month limit starts again: the 1st, in UTC. */
function monthReset(resetsOn: string | null): Date {
  if (resetsOn !== null) return new Date(resetsOn)
  const now = new Date()
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1))
}
