import { useMemo, useRef } from 'react'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import type { ImportReadFailure, ImportSource } from '../../usage/events'
import { failureOfList } from './importReport'
import type { AITextOutcome } from './readWithoutAI'
import type { AIReadResult } from './sources/readWithAI'
import type { PhotoPage } from './sources/usePhotoPages'

/** What an import reports to analytics about its sources and the reads that failed. */
export interface ImportReports {
  /** Forget the last source, so the next choice is reported also when it is the same one. */
  beginImport: () => void
  /** Report the source that the person chose, unless it is the one of their last choice. */
  reportSource: (source: ImportSource) => void
  /** Report a read that failed. A null reason is no failure. */
  reportFailure: (source: ImportSource, reason: ImportReadFailure | null) => void
  /** Report why a list was read by the rules, once for each answer of AI. */
  reportListFailure: (
    outcome: AITextOutcome,
    list: { source: ImportSource; hasTunes: boolean; isTurnedOff: boolean },
  ) => void
  /** Call as photos are sent, so each reason is reported once for all of them. */
  newPhotoRead: (pages: readonly PhotoPage[]) => void
  reportPhotoFailure: (page: PhotoPage, reason: ImportReadFailure | null) => void
}

/** Make the reports of an import. They change only with the analytics client. */
export function useImportReports(): ImportReports {
  const analytics = useAnalytics()
  const lastSource = useRef<ImportSource | null>(null)
  /** The reasons reported for the read that each photo was last part of, by the page's id. */
  const photoFailures = useRef(new Map<number, Set<ImportReadFailure>>())
  /** The answers of AI to a list whose failure was reported. */
  const reportedAnswers = useRef(new WeakSet<AIReadResult>())

  return useMemo(() => {
    const reportFailure: ImportReports['reportFailure'] = (source, reason) => {
      if (reason !== null) analytics.send('import_read_failed', { import_source: source, reason })
    }
    return {
      beginImport: () => {
        lastSource.current = null
      },
      reportSource: (source) => {
        if (lastSource.current === source) return
        lastSource.current = source
        analytics.send('import_source_chosen', { import_source: source })
      },
      reportFailure,
      reportListFailure: (outcome, list) => {
        // The same answer comes again when the text is read again.
        const isReported = typeof outcome === 'object' && reportedAnswers.current.has(outcome)
        if (typeof outcome === 'object') reportedAnswers.current.add(outcome)
        reportFailure(list.source, failureOfList(outcome, { ...list, isReported }))
      },
      newPhotoRead: (pages) => {
        const reported = new Set<ImportReadFailure>()
        for (const { id } of pages) photoFailures.current.set(id, reported)
      },
      reportPhotoFailure: ({ id }, reason) => {
        const reported = photoFailures.current.get(id)
        if (reason === null || reported?.has(reason)) return
        reported?.add(reason)
        reportFailure('photo', reason)
      },
    }
  }, [analytics])
}
