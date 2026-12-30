import type { ReadAllowance } from '../../../api/types'
import { isAnswered } from './readWithAI'
import { photoPagesLeft, type ReadingBlock } from './useAllowance'
import type { PageResults } from './usePageReads'
import { MOST_PAGES, type PhotoPage } from './usePhotoPages'

/** What the photos of an import are, and what limits their reads. */
export interface PhotoState {
  pages: readonly PhotoPage[]
  results: PageResults
  /** The ids of the pages that are being read. */
  underWay: ReadonlySet<number>
  allowance: ReadAllowance | null
  /** Why no photo can be read now, or null. */
  block: ReadingBlock | null
  online: boolean
  /** The ids of the pages whose tunes the review ahead was made with, or null with none ahead. */
  reviewedPages: ReadonlySet<number> | null
}

/**
 * What Continue does on the page of the photos: send them, show the review of those that were
 * read, show what each page gave, or say that there is no connection.
 */
type PhotoStep = 'send' | 'review' | 'show_reads' | 'say_offline'

/** The limits that can end while the import is open, so a page can be tried again. */
const BLOCKS_THAT_END: ReadonlySet<ReadingBlock> = new Set(['day', 'unavailable'])

export interface PhotoSteps {
  /** How many reads Continue uses. */
  uses: number
  /** How many more pages the person can add. */
  room: number
  /** Whether a page was read and gave tunes. */
  hasReadTunes: boolean
  /** Whether the review ahead has the tunes of every page that gave some. */
  canReturnToReview: boolean
  /** Whether a page can be removed: not one that was read or is being read, as its read is spent. */
  canRemove: (page: PhotoPage) => boolean
  /** Whether the person can try to read a page again that gave no answer. */
  canRetry: boolean
  /** Null while Continue can do nothing. */
  next: PhotoStep | null
}

/** Decide what the person can do with the photos of an import, and what Continue does. */
export function photoSteps(state: PhotoState): PhotoSteps {
  const { pages, results, underWay, allowance, block, reviewedPages } = state
  const pagesWithTunes = pages.filter(gaveTunes(results))
  const hasReadTunes = pagesWithTunes.length > 0
  const canReturnToReview =
    reviewedPages !== null && pagesWithTunes.every(({ id }) => reviewedPages.has(id))
  // A page with no usable answer was paid for, so only Try Again sends it once more.
  const unreadCount = pages.filter(({ id }) => !isAnswered(results.get(id))).length
  // A page that failed is read again from the page of the reads, where Back from the review leads.
  const uses = canReturnToReview && pages.every(wasSent(results)) ? 0 : unreadCount
  const pagesLeft = allowance && photoPagesLeft(allowance)
  const isReady = pages.length > 0 && pages.every(({ image }) => image !== null)
  return {
    uses,
    room: Math.max(
      0,
      // A page that failed keeps its place, so it can still be read again.
      Math.min(
        MOST_PAGES - pages.length,
        pagesLeft === null ? MOST_PAGES : pagesLeft - unreadCount,
      ),
    ),
    hasReadTunes,
    canReturnToReview,
    canRemove: (page) => !isRead(results)(page) && !underWay.has(page.id),
    canRetry: canTry(block),
    next: isReady ? nextStep(state, uses, { hasReadTunes, canReturnToReview }) : null,
  }
}

function nextStep(
  { pages, results, block, online }: PhotoState,
  uses: number,
  { hasReadTunes, canReturnToReview }: Pick<PhotoSteps, 'hasReadTunes' | 'canReturnToReview'>,
): PhotoStep | null {
  if (uses > 0 && block === null && online) return 'send'
  // A new review would say nothing of a page whose answer could not be used.
  const hasUnusable = pages.some(({ id }) => results.get(id)?.kind === 'unusable')
  if (hasReadTunes && (canReturnToReview || !hasUnusable)) return 'review'
  // Its page says what each page gave. While a limit holds, only a press there sends one.
  if (hasReadTunes || uses === 0 || (block !== null && canTry(block))) return 'show_reads'
  return block === null ? 'say_offline' : null
}

function canTry(block: ReadingBlock | null): boolean {
  return block === null || BLOCKS_THAT_END.has(block)
}

/** Make the test for a photo page that was read, also one with no tunes. */
export function isRead(results: PageResults): (page: PhotoPage) => boolean {
  return ({ id }) => results.get(id)?.kind === 'ok'
}

/** Make the test for a photo page that was read or failed. A limit stops a page before that. */
function wasSent(results: PageResults): (page: PhotoPage) => boolean {
  return ({ id }) => {
    const result = results.get(id)
    return isAnswered(result) || result?.kind === 'failed' || result?.kind === 'offline'
  }
}

/** Make the test for a photo page whose read gave tunes. */
export function gaveTunes(results: PageResults): (page: PhotoPage) => boolean {
  return ({ id }) => {
    const result = results.get(id)
    return result?.kind === 'ok' && result.tunes.length > 0
  }
}
