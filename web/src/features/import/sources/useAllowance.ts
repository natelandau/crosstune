import { useCallback, useEffect, useRef, useState } from 'react'
import type { ReadAllowance } from '../../../api/types'
import { usePlanOrUnknown } from '../../../billing/usePlan'
import type { AIReadKind } from '../../../db/types'
import { useOnline, useSyncEngine } from '../../../sync/SyncProvider'
import type { ReadLimit } from '../../../sync/types'
import { useLatest } from '../../../ui/useLatest'
import { isAnswered, type AIReadResult } from './readWithAI'

/** Why AI cannot read photos now: a limit that is reached, or reading that is off. */
export type ReadingBlock = ReadLimit | 'unavailable'

// A paste can go on without the allowance, so a slow answer never holds it for long.
const LONGEST_WAIT_MS = 5000

export interface Allowance {
  /** With the reads counted that AI answered since the API gave it. Null while it is not known. */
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
   * Call as a photo or a text is sent, and give the function it returns the answer. The answer
   * says what the allowance does not hold: that a read was counted since, and for photos the
   * limit of the day.
   */
  startRead: (kind: AIReadKind) => (result: AIReadResult) => void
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

/** How many reads of each kind were answered. */
type ReadCounts = Readonly<Record<AIReadKind, number>>

function withReads(allowance: ReadAllowance | null, reads: ReadCounts): ReadAllowance | null {
  return (
    allowance && {
      ...allowance,
      used: allowance.used + reads.photos + reads.text,
      photo_pages_this_month: allowance.photo_pages_this_month + reads.photos,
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
  const isPremium = usePlanOrUnknown().kind === 'premium'
  const isPremiumRef = useLatest(isPremium)
  const [given, setGiven] = useState<ReadAllowance | null>(null)
  /** The reads that were answered since `given` was asked for. */
  const [uncounted, setUncounted] = useState<ReadCounts>({ photos: 0, text: 0 })
  /** What `uncounted` will be, as the allowance is asked for right after a read is counted. */
  const uncountedRef = useRef(uncounted)
  /** An object, so a limit that comes again is not taken for the one before. */
  const [noted, setNoted] = useState<{ block: ReadingBlock } | null>(null)
  const allowance = withReads(given, uncounted)
  const allowanceRef = useLatest(allowance)
  const notedRef = useLatest(noted)
  const reading = useRef<Promise<ReadAllowance | null>>(Promise.resolve(null))

  const countReads = useCallback(({ photos, text }: ReadCounts) => {
    const { current } = uncountedRef
    uncountedRef.current = { photos: current.photos + photos, text: current.text + text }
    setUncounted(uncountedRef.current)
  }, [])
  const refresh = useCallback(() => {
    // The API has counted these by the time it answers.
    const counted = uncountedRef.current
    const read = engine.readAllowance()
    reading.current = read
    void read.then((answer) => {
      // Only the last answer counts: an earlier one can have been given before a read was. With
      // no answer, the last known allowance is still the best one.
      if (!answer || reading.current !== read) return
      setGiven(answer)
      countReads({ photos: -counted.photos, text: -counted.text })
    })
    return read
  }, [engine, countReads])

  /** Whether the allowance can still be asked for once more, as the API can learn of Premium late. */
  const canAskOnceMore = useRef(false)
  /** Ask once more when the API still gives the free plan's allowance to a person with Premium. */
  const askWhenLate = useCallback(
    (answer: ReadAllowance | null) => {
      const isLate = isPremiumRef.current && answer !== null && answer.limit !== null
      if (!isLate || !canAskOnceMore.current) return null
      canAskOnceMore.current = false
      return refresh()
    },
    [isPremiumRef, refresh],
  )

  // Again for each change of the plan, which changes the limits.
  useEffect(() => {
    if (!isActive || !online) return
    canAskOnceMore.current = true
    void refresh()
  }, [isActive, online, isPremium, refresh])

  // The person's next press or key in the import is the moment to ask, so no timer has to. As the
  // press ends, since an answer during it can move the row under the pointer, and the press is lost.
  const isLate = isActive && online && isPremium && given !== null && given.limit !== null
  useEffect(() => {
    if (!isLate) return undefined
    const ask = () => void askWhenLate(given)
    const events = ['pointerup', 'keyup'] as const
    for (const event of events) window.addEventListener(event, ask, { capture: true })
    return () => {
      for (const event of events) window.removeEventListener(event, ask, { capture: true })
    }
  }, [isLate, given, askWhenLate])
  const [wasActive, setWasActive] = useState(isActive)
  if (wasActive !== isActive) {
    setWasActive(isActive)
    setNoted(null)
  }

  // The free reads that ended say nothing about a plan that came since.
  const isNoteOver = noted?.block === 'free' && allowance?.limit === null
  return {
    allowance,
    photosBlock: (isNoteOver ? null : noted?.block) ?? blockOf(allowance),
    latest: async () => {
      // One failed read must not keep AI off for the rest of the import.
      const read = reading.current
        .then((answer) => answer ?? refresh())
        .then(async (answer) => (await askWhenLate(answer)) ?? answer)
      const timeUp = new Promise<null>((resolve) => {
        setTimeout(() => resolve(null), LONGEST_WAIT_MS)
      })
      const answer = await Promise.race([read, timeUp])
      return withReads(answer, uncountedRef.current) ?? allowanceRef.current
    },
    refresh: () => void refresh(),
    startRead: (kind) => {
      const notedBefore = notedRef.current
      return (result) => {
        if (isAnswered(result)) countReads({ photos: 0, text: 0, [kind]: 1 })
        // A text has a daily limit of its own, so its answer says nothing about photos.
        if (kind === 'text') return
        if (result.kind === 'limit') setNoted({ block: result.limit })
        else if (result.kind === 'unavailable') setNoted({ block: 'unavailable' })
        else if (isAnswered(result)) {
          // A page that was sent before the limit was reached says nothing about its end.
          setNoted((current) => (current === notedBefore ? null : current))
        }
      }
    },
  }
}
