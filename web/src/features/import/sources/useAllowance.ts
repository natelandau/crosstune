import { useCallback, useEffect, useRef, useState } from 'react'
import type { ReadAllowance } from '../../../api/types'
import { useOnline, useSyncEngine } from '../../../sync/SyncProvider'
import type { ReadLimit } from '../../../sync/types'
import { useLatest } from '../../../ui/useLatest'
import type { AIReadResult } from './readWithAI'

/** Why AI cannot read photos now: a limit that is reached, or reading that is off. */
export type ReadingBlock = ReadLimit | 'unavailable'

// A paste can go on without the allowance, so a slow answer never holds it for long.
const LONGEST_WAIT_MS = 5000

export interface Allowance {
  /** With the pages counted that were read since the API gave it. Null while it is not known. */
  allowance: ReadAllowance | null
  /** Why photos cannot be read now, or null when they can be, or when nothing says so yet. */
  photosBlock: ReadingBlock | null
  /**
   * Resolves with the allowance once it has been read, again when the last read failed. Null when
   * it is not known.
   */
  latest: () => Promise<ReadAllowance | null>
  /** Read it again, as after reads that were counted. */
  refresh: () => void
  /**
   * Call as a photo is sent, and give the function it returns the answer. The answer says what the
   * allowance does not hold: the limit of the day, and that a page was read since. A text has a
   * daily limit of its own.
   */
  startPhotoRead: () => (result: AIReadResult) => void
}

/** The free AI reads that are left, or null on a plan that has no such limit. */
export function freeReadsLeft({ limit, used }: ReadAllowance): number | null {
  return limit === null ? null : Math.max(0, limit - used)
}

/** How many more photo pages can be read, or null when nothing limits them. */
export function photoPagesLeft(allowance: ReadAllowance): number | null {
  const { photo_pages_per_month: most, photo_pages_this_month: read } = allowance
  return freeReadsLeft(allowance) ?? (most === null ? null : Math.max(0, most - read))
}

function withPagesRead(allowance: ReadAllowance | null, count: number): ReadAllowance | null {
  return (
    allowance && {
      ...allowance,
      used: allowance.used + count,
      photo_pages_this_month: allowance.photo_pages_this_month + count,
    }
  )
}

function blockOf(allowance: ReadAllowance | null): ReadingBlock | null {
  if (!allowance || photoPagesLeft(allowance) !== 0) return null
  // A limit of zero is how reading is turned off for everyone.
  if ((allowance.limit ?? allowance.photo_pages_per_month) === 0) return 'unavailable'
  return allowance.limit === null ? 'month' : 'free'
}

/**
 * The account's AI reads, from the API and nowhere else: another device can have used some.
 *
 * @param isActive - True while an import is open. Each opening reads them again.
 */
export function useAllowance(isActive: boolean): Allowance {
  const engine = useSyncEngine()
  const online = useOnline()
  const [given, setGiven] = useState<ReadAllowance | null>(null)
  /** The pages that were read since `given` was asked for. */
  const [uncounted, setUncounted] = useState(0)
  /** What `uncounted` will be, as the allowance is asked for right after a page is counted. */
  const uncountedRef = useRef(0)
  /** An object, so a limit that comes again is not taken for the one before. */
  const [noted, setNoted] = useState<{ block: ReadingBlock } | null>(null)
  const allowance = withPagesRead(given, uncounted)
  const allowanceRef = useLatest(allowance)
  const notedRef = useLatest(noted)
  const reading = useRef<Promise<ReadAllowance | null>>(Promise.resolve(null))

  const countPages = useCallback((count: number) => {
    uncountedRef.current += count
    setUncounted(uncountedRef.current)
  }, [])
  const refresh = useCallback(() => {
    // The API has counted these by the time it answers.
    const counted = uncountedRef.current
    const read = engine.readAllowance()
    reading.current = read
    void read.then((answer) => {
      // Only the last read counts: an earlier one can have been counted before a page was. With
      // no answer, the last known allowance is still the best one.
      if (!answer || reading.current !== read) return
      setGiven(answer)
      countPages(-counted)
    })
    return read
  }, [engine, countPages])

  useEffect(() => {
    if (isActive && online) void refresh()
  }, [isActive, online, refresh])
  const [wasActive, setWasActive] = useState(isActive)
  if (wasActive !== isActive) {
    setWasActive(isActive)
    setNoted(null)
  }

  return {
    allowance,
    photosBlock: noted?.block ?? blockOf(allowance),
    latest: async () => {
      // One failed read must not keep AI off for the rest of the import.
      const read = reading.current.then((answer) => answer ?? refresh())
      const timeUp = new Promise<null>((resolve) => {
        setTimeout(() => resolve(null), LONGEST_WAIT_MS)
      })
      const answer = await Promise.race([read, timeUp])
      return withPagesRead(answer, uncountedRef.current) ?? allowanceRef.current
    },
    refresh: () => void refresh(),
    startPhotoRead: () => {
      const notedBefore = notedRef.current
      return (result) => {
        if (result.kind === 'limit') setNoted({ block: result.limit })
        else if (result.kind === 'unavailable') setNoted({ block: 'unavailable' })
        else if (result.kind === 'ok') {
          countPages(1)
          // A page that was sent before the limit was reached says nothing about its end.
          setNoted((current) => (current === notedBefore ? null : current))
        }
      }
    },
  }
}
