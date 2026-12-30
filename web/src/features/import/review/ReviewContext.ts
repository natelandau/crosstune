import { createContext, useContext } from 'react'
import type { ReviewSession } from './useReview'

/**
 * The review, for the parts inside a row that are open. A row itself takes plain props instead,
 * so a typed letter does not draw every row again.
 */
export const ReviewContext = createContext<ReviewSession | null>(null)

export function useReviewContext(): ReviewSession {
  const review = useContext(ReviewContext)
  if (!review) throw new Error('useReviewContext: expected a ReviewContext around it, got none')
  return review
}
