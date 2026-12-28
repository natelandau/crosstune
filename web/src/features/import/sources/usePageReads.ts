import { useCallback, useRef, useState } from 'react'
import { useSyncEngine } from '../../../sync/SyncProvider'
import { readPages } from './readPages'
import { isAnswered, readWithAI, type AIReadResult } from './readWithAI'
import type { PhotoPage } from './usePhotoPages'

/** What each page that was read gave, by the page's id. */
export type PageResults = ReadonlyMap<number, AIReadResult>

const NO_RESULTS: PageResults = new Map()

/** The answers that every page not sent yet would get too. */
const STOPS_WAITING_PAGES: ReadonlySet<AIReadResult['kind']> = new Set([
  'limit',
  'unavailable',
  'not_allowed',
])

export interface ReadCallbacks {
  /** Whether the person allows photos to be sent, as it is stored now. Asked before each send. */
  isAllowed: () => Promise<boolean>
  /** Called as each page is sent. What it returns gets the answer, also after the person left. */
  onSend: () => (result: AIReadResult) => void
  /**
   * Called with what each page gave, or why it was not sent, unless the person left the reads.
   * Never for a page that may not be sent any more.
   */
  onPageEnd: (page: PhotoPage, result: AIReadResult) => void
  /** Called each time no read is under way any more, also after the person left the reads. */
  onIdle: () => void
  /** Called each time no page is left to read, unless the person left the reads. */
  onSettled: (results: PageResults) => void
  /**
   * Called in place of `onSettled` when pages were not sent because photos may not be any more.
   * The pages that were sent before have their results by then.
   */
  onNotAllowed: (results: PageResults) => void
}

/** The read of one page. */
interface PageRead {
  answer: Promise<AIReadResult>
  /** Aborts at a no to photos. */
  refusal: AbortSignal
}

/** The reads that the person waits for. */
interface Run {
  leave: () => void
  retry: (page: PhotoPage) => void
}

export interface PageReads {
  /** A page that still waits, is being read, or was not sent has none. */
  results: PageResults
  /** The ids of the pages that are being read, also after the person left the reads. */
  underWay: ReadonlySet<number>
  /** True while the person waits for a page. */
  isReading: boolean
  /**
   * Read the pages, without those that were read before: each read can cost the person one. A page
   * whose read is under way is not sent again. `again` is a page that the person asked for, which
   * is sent also when its answer gave nothing.
   */
  start: (pages: readonly PhotoPage[], callbacks: ReadCallbacks, again?: PhotoPage) => void
  /** Whether the person is still at the last start, so `retry` can add to it. */
  hasRun: () => boolean
  /** Read one more page, or one page again, after those of the last start. */
  retry: (page: PhotoPage) => void
  /** Send no more pages. The reads under way go on, as they can count, and keep their answers. */
  leave: () => void
  /**
   * End the reads that wait for a busy server, for a no to photos. A request under way goes on, and
   * its answer is kept.
   */
  refuse: () => void
  /** Stop every read and forget the answers, for photos that are given up or were added. */
  stop: () => void
  /** Show no results. Can be called while drawing, with `stop` before or after it. */
  clear: () => void
}

/**
 * The place of the first page that is being read, or null when none is. Between two reads it is
 * the first page with no result, which is read next.
 */
export function readingPlace(
  pages: readonly PhotoPage[],
  { results, underWay }: Pick<PageReads, 'results' | 'underWay'>,
): number | null {
  const place = pages.findIndex(({ id }) => underWay.has(id))
  const next = place < 0 ? pages.findIndex(({ id }) => !results.has(id)) : place
  return next < 0 ? null : next
}

/** The photo's bytes in base64, with no prefix. */
function base64Of(blob: Blob): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader()
    reader.onload = () => {
      const url = String(reader.result)
      resolve(url.slice(url.indexOf(',') + 1))
    }
    reader.onerror = () => reject(reader.error ?? new DOMException('', 'NotReadableError'))
    reader.readAsDataURL(blob)
  })
}

/** Read the photo pages of an import with AI. */
export function usePageReads(): PageReads {
  const engine = useSyncEngine()
  const [results, setResults] = useState(NO_RESULTS)
  const [isReading, setIsReading] = useState(false)
  /** What `results` shows, for the reads that end before it is drawn. */
  const answers = useRef(new Map<number, AIReadResult>())
  const reads = useRef(new Map<number, PageRead>())
  /** The pages of `reads`, for the screen. */
  const [underWay, setUnderWay] = useState<ReadonlySet<number>>(new Set())
  const stopper = useRef<AbortController | null>(null)
  /** What ends the reads at a no. */
  const refuser = useRef<AbortController | null>(null)
  const run = useRef<Run | null>(null)

  const leave = useCallback(() => {
    run.current?.leave()
    run.current = null
    setIsReading(false)
  }, [])
  const stop = useCallback(() => {
    leave()
    stopper.current?.abort()
    stopper.current = null
    reads.current.clear()
    setUnderWay(new Set())
    answers.current.clear()
  }, [leave])

  const showAnswers = () => setResults(new Map(answers.current))
  const give = (id: number, result: AIReadResult) => {
    answers.current.set(id, result)
    showAnswers()
  }

  const start = (
    pages: readonly PhotoPage[],
    { isAllowed, onSend, onPageEnd, onIdle, onSettled, onNotAllowed }: ReadCallbacks,
    again?: PhotoPage,
  ) => {
    leave()
    stopper.current ??= new AbortController()
    const { signal } = stopper.current

    const sendPage = async ({ image }: PhotoPage, refusal: AbortSignal): Promise<AIReadResult> => {
      if (!image) return { kind: 'failed' }
      let image_base64: string
      try {
        image_base64 = await base64Of(image.blob)
      } catch (error) {
        if (!(error instanceof DOMException)) throw error
        return { kind: 'failed', cause: 'unreadable_file' }
      }
      const send = engine.readTunes
      return readWithAI({ image_base64 }, { send, isAllowed, signal, refusal })
    }
    /** Read a page to its end, whether the person still waits for it or not. */
    const readPage = async (page: PhotoPage, refusal: AbortSignal): Promise<AIReadResult> => {
      const onResult = onSend()
      const result = await sendPage(page, refusal)
      if (signal.aborted) return result
      reads.current.delete(page.id)
      setUnderWay(new Set(reads.current.keys()))
      // A page that was not sent stays without a result.
      if (result.kind !== 'not_allowed') {
        give(page.id, result)
        onResult(result)
      }
      if (reads.current.size === 0) onIdle()
      return result
    }

    const startRead = (page: PhotoPage): PageRead => {
      refuser.current ??= new AbortController()
      const { signal: refusal } = refuser.current
      const read = { answer: readPage(page, refusal), refusal }
      reads.current.set(page.id, read)
      setUnderWay(new Set(reads.current.keys()))
      return read
    }

    let isLeft = false
    /** Why the pages that wait cannot be read either. */
    let blocked: AIReadResult | null = null
    const send = async (page: PhotoPage): Promise<AIReadResult> => {
      if (blocked) return blocked
      if (isLeft) return { kind: 'failed' }
      const read = reads.current.get(page.id) ?? startRead(page)
      // The person said yes again since the no that ends this read.
      const isRefusedBefore = read.refusal.aborted
      let result = await read.answer
      if (isRefusedBefore && result.kind === 'not_allowed' && !isLeft) {
        result = await startRead(page).answer
      }
      if (STOPS_WAITING_PAGES.has(result.kind)) blocked = result
      return result
    }

    for (const { id } of pages) {
      const answer = answers.current.get(id)
      const isKept = id === again?.id ? answer?.kind === 'ok' : isAnswered(answer)
      if (!isKept) answers.current.delete(id)
    }
    showAnswers()
    setIsReading(true)
    const unread = pages.filter(({ id }) => !answers.current.has(id))
    /** The pages of this run that wait or are being read. */
    const queuedIds = new Set(unread.map(({ id }) => id))
    const queue = readPages(
      unread,
      send,
      (page, result) => {
        const { id } = page
        queuedIds.delete(id)
        if (isLeft || result.kind === 'not_allowed') return
        // Only a page that was not sent has no answer yet.
        if (!answers.current.has(id)) give(id, result)
        onPageEnd(page, result)
      },
      () => {
        if (isLeft) return
        setIsReading(false)
        const results = new Map(answers.current)
        if (blocked?.kind === 'not_allowed') onNotAllowed(results)
        else onSettled(results)
      },
    )
    run.current = {
      leave: () => {
        isLeft = true
      },
      retry: (page) => {
        // As after a second click, or an answer that came with the first one.
        if (queuedIds.has(page.id) || answers.current.get(page.id)?.kind === 'ok') return
        queuedIds.add(page.id)
        blocked = null
        answers.current.delete(page.id)
        showAnswers()
        setIsReading(true)
        queue.retry(page)
      },
    }
  }

  return {
    results,
    underWay,
    isReading,
    start,
    hasRun: () => run.current !== null,
    retry: (page) => run.current?.retry(page),
    leave,
    refuse: () => {
      refuser.current?.abort()
      // A read after a later yes is a new one.
      refuser.current = null
    },
    stop,
    clear: () => setResults(NO_RESULTS),
  }
}
