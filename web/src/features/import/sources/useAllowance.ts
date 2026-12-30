import { useCallback, useEffect, useRef, useState } from 'react'
import type { ReadAllowance } from '../../../api/types'
import { usePlanOrUnknown } from '../../../billing/usePlan'
import type { AIReadKind } from '../../../db/types'
import { useOnline, useSyncEngine } from '../../../sync/SyncProvider'
import type { ReadLimit } from '../../../sync/types'
import { useLatest } from '../../../ui/useLatest'
import { isAnswered, type AIReadResult } from './readWithAI'
import { withinTime } from './waitFor'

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
   * True while the free plan's number of reads can still come. False for a person known to have
   * Premium, offline, and once the last request got no answer.
   */
  awaitsFreeLimit: boolean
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

/** A photo or a text that was sent. The object itself tells one read from another. */
interface SentRead {
  kind: AIReadKind
}

interface KnownAllowance {
  /** The last answer of the API. */
  given: ReadAllowance | null
  /** The reads that AI answered and that `given` does not count. */
  uncounted: readonly SentRead[]
}

function allowanceOf({ given, uncounted }: KnownAllowance): ReadAllowance | null {
  return (
    given && {
      ...given,
      used: given.used + uncounted.length,
      photo_pages_this_month:
        given.photo_pages_this_month + uncounted.filter(({ kind }) => kind === 'photos').length,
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
  const [known, setKnown] = useState<KnownAllowance>({ given: null, uncounted: [] })
  /** What `known` will be, for a caller that cannot wait until it is rendered. */
  const knownRef = useRef(known)
  /** The reads with no answer yet that `given` does not count. */
  const underWay = useRef(new Set<SentRead>())
  /** An object, so a limit that comes again is not taken for the one before. */
  const [noted, setNoted] = useState<{ block: ReadingBlock } | null>(null)
  /** Whether the last request ended with no answer. A new one keeps it until an answer comes. */
  const [isUnanswered, setIsUnanswered] = useState(false)
  const { given } = known
  const allowance = allowanceOf(known)
  const notedRef = useLatest(noted)
  const reading = useRef<Promise<ReadAllowance | null>>(Promise.resolve(null))
  /**
   * The numbers of the last request, of the last one that ended, with or without an answer, and
   * of the last one whose answer was used.
   */
  const requests = useRef({ last: 0, ended: 0, used: 0 })
  /**
   * Whether the allowance can be asked for once more, as the API can learn of Premium late: only
   * after the request with this number, or one after it, ended. Null once it was asked for.
   */
  const onceMoreAfter = useRef<number | null>(null)

  const changeKnown = useCallback((next: KnownAllowance) => {
    knownRef.current = next
    setKnown(next)
  }, [])
  const refresh = useCallback(() => {
    const request = ++requests.current.last
    // The API counts a read as it gets it. One that is still prepared, or that waits for a busy
    // server, can be missing until the refresh after the reads. The API enforces the limit.
    const counted = new Set([...knownRef.current.uncounted, ...underWay.current])
    const read = engine.readAllowance()
    reading.current = read
    void read.then((answer) => {
      requests.current.ended = Math.max(requests.current.ended, request)
      if (request === requests.current.last) setIsUnanswered(answer === null)
      // An answer to an earlier request can have been given before a read was. With no answer,
      // the last known allowance is still the best one.
      if (!answer || request < requests.current.used) return
      requests.current.used = request
      for (const sent of counted) underWay.current.delete(sent)
      const uncounted = knownRef.current.uncounted.filter((sent) => !counted.has(sent))
      changeKnown({ given: answer, uncounted })
    })
    return read
  }, [engine, changeKnown])

  /** Ask once more when the API still gives the free plan's allowance to a person with Premium. */
  const askWhenLate = useCallback(() => {
    const { given } = knownRef.current
    const isLate = isPremiumRef.current && given !== null && given.limit !== null
    const after = onceMoreAfter.current
    if (!isLate || after === null || requests.current.ended < after) return null
    onceMoreAfter.current = null
    return refresh()
  }, [isPremiumRef, refresh])

  // Again for each change of the plan, which changes the limits.
  useEffect(() => {
    if (!isActive || !online) return
    void refresh()
    onceMoreAfter.current = requests.current.last
  }, [isActive, online, isPremium, refresh])

  // The person's next press or key in the import is the moment to ask, so no timer has to. As the
  // press ends, since an answer during it can move the row under the pointer, and the press is lost.
  const isLate = isActive && online && isPremium && given !== null && given.limit !== null
  useEffect(() => {
    if (!isLate) return undefined
    const ask = () => void askWhenLate()
    const events = ['pointerup', 'keyup'] as const
    for (const event of events) window.addEventListener(event, ask, { capture: true })
    return () => {
      for (const event of events) window.removeEventListener(event, ask, { capture: true })
    }
  }, [isLate, askWhenLate])
  const [wasActive, setWasActive] = useState(isActive)
  if (wasActive !== isActive) {
    setWasActive(isActive)
    setNoted(null)
    setIsUnanswered(false)
  }

  // The free reads that ended say nothing about a plan that came since.
  const isNoteOver = noted?.block === 'free' && allowance?.limit === null
  return {
    allowance,
    photosBlock: (isNoteOver ? null : noted?.block) ?? blockOf(allowance),
    awaitsFreeLimit: allowance === null && !isPremium && online && !isUnanswered,
    latest: async () => {
      // One failed read must not keep AI off for the rest of the import.
      const read = reading.current.then((answer) => answer ?? refresh()).then(() => askWhenLate())
      await withinTime(read, LONGEST_WAIT_MS, null)
      return allowanceOf(knownRef.current)
    },
    refresh: () => void refresh(),
    startRead: (kind) => {
      const notedBefore = notedRef.current
      const sent: SentRead = { kind }
      underWay.current.add(sent)
      return (result) => {
        const isUncounted = underWay.current.delete(sent)
        if (isUncounted && isAnswered(result)) {
          const { given, uncounted } = knownRef.current
          changeKnown({ given, uncounted: [...uncounted, sent] })
        }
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
