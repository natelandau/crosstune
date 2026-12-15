import { useLayoutEffect, useRef } from 'react'
import { messageFor, useAction } from './useAction'
import { useLatest } from './useLatest'

/** What every picker visit tracks, beside the caller's own fields. */
export interface PickerVisitState {
  /** The sheet has closed since this visit opened, so its inline error has no surface. */
  gone: boolean
}

export interface PickerVisit<V extends object> {
  /**
   * Runs `work` for the open visit, unless work for the same `key` still runs, since two taps in
   * one tick both read the same state. A refusal shows inline while the visit that made it is
   * open, and as a toast once it has closed. `settled` runs after the work, whatever its end.
   */
  change: (
    key: string | symbol,
    work: (at: V & PickerVisitState) => Promise<void>,
    settled?: (at: V & PickerVisitState) => void,
  ) => void
  /** Whether `at` is still the open visit, so its results may change what the sheet shows. */
  isCurrent: (at: V & PickerVisitState) => boolean
  /** The open visit, for a caller that ends it before `open` turns false, such as on Done. */
  current: () => V & PickerVisitState
  /** The last refusal of a change, while the visit that made it is still open. */
  error: string | null
  clearError: () => void
}

/**
 * Track one visit to a picker that applies each pick at once and closes on Done whatever is in
 * flight, so a pick that outlives its visit reports as a toast rather than landing inline on a
 * later one. A visit starts whenever `open` turns true, and ends whenever it turns false, also
 * when the sheet closes with no Done, such as when browser Back leaves the page.
 * @param start The caller's own fields for a new visit.
 * @param toast Shows a refusal that outlived its visit.
 */
export function usePickerVisit<V extends object>(
  open: boolean,
  start: () => V,
  toast: (message: string) => void,
): PickerVisit<V> {
  const { error, run, clear } = useAction()
  const changing = useRef(new Set<string | symbol>())
  const startRef = useLatest(start)
  const visit = useRef<V & PickerVisitState>({ ...start(), gone: false })

  useLayoutEffect(() => {
    if (open) visit.current = { ...startRef.current(), gone: false }
    else visit.current.gone = true
  }, [open, startRef])

  const isCurrent = (at: V & PickerVisitState) => at === visit.current

  const change: PickerVisit<V>['change'] = (key, work, settled) => {
    if (changing.current.has(key)) return
    changing.current.add(key)
    const at = visit.current
    run(async () => {
      try {
        await work(at)
      } catch (caught) {
        if (!at.gone && isCurrent(at)) throw caught
        toast(messageFor(caught))
      } finally {
        changing.current.delete(key)
        settled?.(at)
      }
    })
  }

  return { change, isCurrent, current: () => visit.current, error, clearError: clear }
}
